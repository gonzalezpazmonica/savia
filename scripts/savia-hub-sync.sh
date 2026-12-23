#!/usr/bin/env bash
# savia-hub-sync.sh — status / push / pull / flight de SaviaHub (skill savia-hub-sync)
# Uso: bash scripts/savia-hub-sync.sh {status | push [--yes] [--force] | pull [--force] | flight on|off}
# Exit: 0 ok · 1 uso o fallo local de git · 2 hub no inicializado · 3 sin remote · 4 modo vuelo activo
#       5 remote inalcanzable · 6 fichero local o ignorado rastreado (fuga) · 7 remote por delante · 8 conflicto
#       9 posible secreto en el contenido a subir (control fail-closed, también en la vista previa)
set -uo pipefail

HUB="${SAVIA_HUB_PATH:-$HOME/.savia-hub}"
CFG="$HUB/.savia-hub-config.md"
QUEUE="$HUB/.sync-queue.jsonl"
LOCAL_ONLY=(.savia-hub-config.md .sync-queue.jsonl)
NET_TIMEOUT="${SAVIA_HUB_NET_TIMEOUT:-20}"
export GIT_TERMINAL_PROMPT=0

die() { echo "ERROR: $2" >&2; exit "$1"; }
g() { git -C "$HUB" "$@"; }

set_cfg() {  # set_cfg clave valor — crea la config mínima si falta
  [ -f "$CFG" ] || printf -- '---\nversion: 1\nflight_mode: false\nlast_sync: null\n---\n' > "$CFG"
  if grep -q "^$1:" "$CFG"; then sed -i "s|^$1:.*|$1: $2|" "$CFG"
  else sed -i "1a $1: $2" "$CFG"; fi
}
has_remote() { g remote get-url origin >/dev/null 2>&1; }
in_flight() { grep -q '^flight_mode: true' "$CFG" 2>/dev/null; }
net_fetch() { timeout "$NET_TIMEOUT" git -C "$HUB" fetch -q origin 2>/dev/null; }
remote_branch() { g rev-parse --verify -q "refs/remotes/origin/$BR" >/dev/null; }
require_remote() {  # require_remote <force>: remote, modo vuelo y red, en ese orden
  has_remote || die 3 "Remote no configurado — solo modo local. Nada que sincronizar."
  if in_flight && [ "$1" != 1 ]; then die 4 "Modo vuelo activo: sync bloqueado (flight off o --force)"; fi
  net_fetch || die 5 "Remote inalcanzable ($(g remote get-url origin)). Sin cambios en el remote; usa flight on si sigues sin red."
}
guard_local_only() {  # antes de stagear: exclusión asegurada (también en hubs antiguos) y nada local rastreado
  local ex="$HUB/.git/info/exclude" f
  mkdir -p "$HUB/.git/info"; touch "$ex"
  for f in "${LOCAL_ONLY[@]}"; do
    grep -qxF "$f" "$ex" || echo "$f" >> "$ex"
    [ -z "$(g ls-files -- "$f")" ] || die 6 "$f está rastreado por git: contiene config local y no debe subir. git rm --cached $f"
    [ ! -e "$HUB/$f" ] || g check-ignore -q -- "$f" || die 6 "$f no queda ignorado (¿regla ! en .gitignore?): no se sube"
  done
}
# Patrones de secreto; control propio que falla cerrado (error de lectura o escaneo = bloqueo).
SECRET_RX='(AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{20,}|AIza[0-9A-Za-z_-]{35}|sk-[A-Za-z0-9]{32,}|xox[baprs]-[A-Za-z0-9-]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY)|((password|passwd|pwd|secret|token|api[_-]?key|credential)s?[[:space:]]*[:=][[:space:]]*["'"'"']?[^[:space:]"'"'"']{6,})'
guard_ignored_tracked() {  # rastreado o preparado a la fuerza pese a estar ignorado: no se sube
  local bad; bad=$(g ls-files -ci --exclude-standard) || die 6 "no se pudo comprobar los ficheros ignorados"
  [ -z "$bad" ] || die 6 "Ficheros ignorados pero rastreados/preparados a la fuerza: $(echo "$bad" | tr '\n' ' ')— git rm --cached"
}
scan_content() {  # scan_content <fichero-con-rutas-NUL> <base>: ficheros a subir + commits sin subir (base..HEAD)
  local f hits="" d
  while IFS= read -r -d '' f; do
    [ -n "$f" ] || continue
    # borrado en el árbol de trabajo: nada que leer; cualquier otra ruta ilegible es fallo, nunca «continue»
    [ -e "$HUB/$f" ] || [ -L "$HUB/$f" ] || continue
    [ -d "$HUB/$f" ] && continue
    grep -aEiq -e "$SECRET_RX" -- "$HUB/$f"
    case $? in 0) hits="$hits $f" ;; 1) ;; *) die 9 "no se pudo escanear $f: push bloqueado" ;; esac
  done < "$1"
  d=$(g diff -U0 --no-color "$2" HEAD) || die 9 "no se pudo escanear los commits sin subir: push bloqueado"
  grep -aE '^\+[^+]' <<< "$d" | grep -aEiq -e "$SECRET_RX"
  case $? in 0) hits="$hits (commits sin subir)" ;; 1) ;; *) die 9 "escaneo de commits fallido: push bloqueado" ;; esac
  [ -z "$hits" ] || die 9 "Posible secreto/credencial en:$hits. Nada subido. Retíralo (los secretos no van al SaviaHub)."
}
mark_synced() { set_cfg last_sync "\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\""; [ -f "$QUEUE" ] && : > "$QUEUE"; return 0; }

g rev-parse --verify -q HEAD >/dev/null 2>&1 || die 2 "SaviaHub no inicializado en $HUB (bash scripts/savia-hub-init.sh)"
BR="$(g branch --show-current)"; BR="${BR:-main}"
CMD="${1:-}"; shift || true
YES=0; FORCE=0
for a in "$@"; do
  case "$a" in --yes) YES=1 ;; --force) FORCE=1 ;; on|off) MODE="$a" ;; *) die 1 "argumento desconocido: $a" ;; esac
done

case "$CMD" in
status)
  pending=$(g status --porcelain | wc -l)
  echo "Ruta:        $HUB"
  echo "Flight mode: $(in_flight && echo ON || echo OFF)"
  echo "Last sync:   $(sed -n 's/^last_sync: *//p' "$CFG" 2>/dev/null | tr -d '"')"
  echo "Clientes:    $(find "$HUB/clients" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l) · Users: $(find "$HUB/users" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l)"
  echo "Pendientes:  $pending cambios sin commit"
  if ! has_remote; then echo "Sync:        solo local (sin remote configurado)"
  elif ! net_fetch; then echo "Sync:        remote inalcanzable ($(g remote get-url origin)) — estado desconocido"
  elif ! remote_branch; then echo "Sync:        remote sin rama $BR — todo pendiente de push"
  else
    ahead=$(g rev-list --count "origin/$BR..HEAD"); behind=$(g rev-list --count "HEAD..origin/$BR")
    if [ "$ahead$behind$pending" = 000 ]; then echo "Sync:        sincronizado con origin/$BR"
    else echo "Sync:        $ahead commits por subir, $behind por bajar, $pending sin commit"; fi
  fi ;;
push)
  require_remote "$FORCE"
  guard_local_only
  guard_ignored_tracked
  # Lista NUL-separada y sin entrecomillar (nombres con espacios o no ASCII): es lo que `git add -A` va a confirmar.
  FL="$(mktemp)" || die 9 "no se pudo crear el fichero temporal del escaneo: push bloqueado"
  trap 'rm -f "$FL"' EXIT
  if remote_branch; then
    [ "$(g rev-list --count "HEAD..origin/$BR")" -eq 0 ] || die 7 "El remote tiene cambios nuevos: ejecuta pull antes de push"
    BASE="origin/$BR"
    { g diff -z --name-only "origin/$BR..HEAD" && g diff -z --name-only HEAD && g ls-files -z --others --exclude-standard; } > "$FL" \
      || die 9 "no se pudo listar lo que se va a subir: push bloqueado"
  else
    BASE=4b825dc642cb6eb9a060e54bf8d69288fbee4904
    { g ls-tree -r -z --name-only HEAD && g diff -z --name-only HEAD && g ls-files -z --others --exclude-standard; } > "$FL" \
      || die 9 "no se pudo listar lo que se va a subir: push bloqueado"
  fi
  files=$(tr '\0' '\n' < "$FL" | sort -u)
  if [ -z "$files" ]; then echo "Nada que sincronizar"; mark_synced; exit 0; fi
  scan_content "$FL" "$BASE"
  echo "Se van a subir $(echo "$files" | wc -l) ficheros a origin/$BR:"; echo "$files" | sed 's/^/  /'
  if [ "$YES" != 1 ]; then echo "Vista previa: nada subido. Confirma con el PM y repite con --yes."; exit 0; fi
  g add -A || die 1 "git add -A falló (¿index.lock?): nada confirmado ni subido; last_sync sin tocar"
  if ! g diff --cached --quiet; then
    g commit -q -m "[savia-hub] sync: $(g diff --cached --name-only | wc -l) ficheros" || die 1 "git commit falló"
  fi
  timeout "$NET_TIMEOUT" git -C "$HUB" push -q -u origin "HEAD:refs/heads/$BR" 2>&1 \
    || die 5 "Push fallido: remote inalcanzable o rechazado. Commit local conservado."
  mark_synced; echo "Sincronizado: origin/$BR al día" ;;
pull)
  require_remote "$FORCE"
  guard_local_only
  if ! remote_branch; then echo "Remote sin rama $BR: nada que bajar"; mark_synced; exit 0; fi
  [ -z "$(g ls-tree -r --name-only "origin/$BR" -- "${LOCAL_ONLY[@]}")" ] \
    || die 6 "El remote rastrea config local (fuga previa): el pull la pisaría. Retírala del remote antes."
  if [ "$(g rev-list --count "HEAD..origin/$BR")" -eq 0 ]; then echo "Ya actualizado"; mark_synced; exit 0; fi
  if [ -n "$(g status --porcelain)" ]; then
    g add -A && g commit -q -m "[savia-hub] local: cambios previos al pull" || die 1 "no se pudo commitear lo local"
  fi
  if ! rebase_err=$(g rebase -q "origin/$BR" 2>&1); then
    if ! (cd "$HUB" && { [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; }); then
      echo "$rebase_err" >&2
      die 1 "git rebase no llegó a empezar: nada bajado y tu versión local sigue commiteada."
    fi
    conflicts=$(g diff --name-only --diff-filter=U)
    aborted=1; g rebase --abort || aborted=0
    echo "Conflicto en:"; echo "$conflicts" | sed 's/^/  /'
    [ "$aborted" = 1 ] || die 8 "Conflicto y rebase --abort falló: el rebase puede seguir a medias. Antes de tocar nada, mira git -C \"$HUB\" status. NUNCA se auto-resuelve; decide el PM."
    die 8 "Conflicto: NUNCA se auto-resuelve. Rebase abortado; tu versión local intacta. El PM decide (local, remoto o merge manual)."
  fi
  mark_synced; echo "Actualizado desde origin/$BR" ;;
flight)
  case "${MODE:-}" in
  on)  set_cfg flight_mode true; echo "Modo vuelo activado: push y pull bloqueados" ;;
  off) set_cfg flight_mode false; echo "Modo vuelo desactivado; no se ha sincronizado nada: ejecuta pull y luego push." ;;
  *) die 1 "uso: flight on|off" ;;
  esac ;;
*) die 1 "uso: savia-hub-sync.sh {status | push [--yes] [--force] | pull [--force] | flight on|off}" ;;
esac
