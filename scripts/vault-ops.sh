#!/usr/bin/env bash
# vault-ops.sh — Personal Vault operations library (N3). Sourced by vault.sh.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib/path-contain.sh"

# ── Helpers de seguridad (aud2 personal-vault) ──────────────────────────────
# El slug es un nombre, nunca una ruta: sin separadores ni '..'.
valid_slug() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$1" != *..* ]]; }

# Lee active_slug del perfil activo; imprime vacío si no hay. Falla si es inválido.
read_active_slug() {
  local f="$WORKSPACE_ROOT/.claude/profiles/active-user.md" slug=""
  [[ -f "$f" ]] && slug=$(grep -oP 'active_slug:\s*\K\S+' "$f" 2>/dev/null || true)
  if [[ -n "$slug" ]] && ! valid_slug "$slug"; then
    echo "ERROR: active_slug inválido (solo nombre, sin rutas)." >&2; return 1
  fi
  printf '%s' "$slug"
}

# Directorio real, no enlace, sin enlaces dentro.
# Fail-closed: si find falla (permisos, I/O) el árbol NO se da por limpio.
tree_has_no_links() {
  [[ -d "$1" && ! -L "$1" ]] || return 1
  local out
  out=$(find "$1" -type l -print -quit) || return 1
  [[ -z "$out" ]]
}

# Remote aprobado explícitamente (env o fichero local); nada se publica sin aprobar.
remote_approved() {
  local r="$1" f="$HOME/.savia/personal-vault-approved-remote"
  [[ -n "${VAULT_APPROVED_REMOTE:-}" && "$r" == "$VAULT_APPROVED_REMOTE" ]] && return 0
  [[ -f "$f" ]] && grep -qxF -- "$r" "$f"
}

# ── Init ──────────────────────────────────────────────────────────────────────
do_init() {
  if vault_exists; then
    echo "Vault already exists at $VAULT_PATH"; do_status; return 0
  fi

  local slug; slug=$(read_active_slug) || return 1

  echo "Creating vault at $VAULT_PATH ..."
  mkdir -p "$VAULT_PATH"/{profile,rules,globals,instincts,memory,cache,history}

  local migrated=0 profile_copied=0
  local psrc="$WORKSPACE_ROOT/.claude/profiles/users/$slug"
  if [[ -n "$slug" && -e "$psrc" ]]; then
    if tree_has_no_links "$psrc"; then
      if cp -r "$psrc/"* "$VAULT_PATH/profile/" 2>/dev/null; then
        migrated=$((migrated+1)); profile_copied=1
        echo "  Migrated profile ($slug)"
      else
        echo "  SKIP profile ($slug): la copia falló; el origen no se toca"
      fi
    else
      echo "  SKIP profile ($slug): enlace simbólico en la fuente"
    fi
  fi
  if [[ -d "$HOME/.claude/rules" ]]; then
    cp "$HOME/.claude/rules/"*.md "$VAULT_PATH/rules/" 2>/dev/null && migrated=$((migrated+1))
    echo "  Migrated user rules"
  fi
  if [[ -f "$HOME/.claude/CLAUDE.md" ]]; then
    cp "$HOME/.claude/CLAUDE.md" "$VAULT_PATH/globals/CLAUDE.md" 2>/dev/null && migrated=$((migrated+1))
    echo "  Migrated global CLAUDE.md"
  fi
  if [[ -f "$WORKSPACE_ROOT/.claude/instincts/registry.json" && ! -L "$WORKSPACE_ROOT/.claude/instincts/registry.json" ]]; then
    cp "$WORKSPACE_ROOT/.claude/instincts/registry.json" "$VAULT_PATH/instincts/" 2>/dev/null && migrated=$((migrated+1))
    echo "  Migrated instincts"
  fi

  cat > "$VAULT_PATH/CLAUDE.md" << 'EOF'
# Personal Vault — N3 (USUARIO)
> Datos personales. NUNCA mezclar con datos de proyecto (N4) ni empresa (N2).
## Estructura
- profile/ — identity, tone, workflow, tools, preferences
- rules/ — reglas personales del usuario
- globals/ — CLAUDE.md personal
- instincts/ — patrones aprendidos
- memory/ — memoria persistente cross-project N3
- cache/ — logs de confianza y contexto
- history/ — registro de sincronizaciones
EOF

  printf "cache/*.log\nhistory/sync-log.jsonl\n*.tmp\n*.bak\n" > "$VAULT_PATH/.gitignore"

  git -C "$VAULT_PATH" init -b main > /dev/null 2>&1
  git -C "$VAULT_PATH" add -A > /dev/null 2>&1
  git -C "$VAULT_PATH" commit -m "feat: initial vault" > /dev/null 2>&1

  local junctions=0
  if [[ -n "$slug" && "$profile_copied" -eq 1 ]]; then
    local profile_src="$WORKSPACE_ROOT/.claude/profiles/users/$slug"
    if [[ -d "$profile_src" && ! -L "$profile_src" ]]; then
      rm -rf "$profile_src"
      create_junction "$VAULT_PATH/profile" "$profile_src" && junctions=$((junctions+1))
      echo "  Junction: profiles/users/$slug/ -> vault/profile/"
    fi
  fi
  if [[ -d "$WORKSPACE_ROOT/.claude/instincts" && ! -L "$WORKSPACE_ROOT/.claude/instincts" ]]; then
    rm -rf "$WORKSPACE_ROOT/.claude/instincts"
    create_junction "$VAULT_PATH/instincts" "$WORKSPACE_ROOT/.claude/instincts" && junctions=$((junctions+1))
    echo "  Junction: .claude/instincts/ -> vault/instincts/"
  fi

  echo "Vault initialized: $VAULT_PATH ($migrated migrated, $junctions junctions, N3)"
}

# ── Sync ──────────────────────────────────────────────────────────────────────
do_sync() {
  if ! vault_exists; then echo "ERROR: No vault. Run vault.sh init"; return 1; fi
  local changes
  changes=$(git -C "$VAULT_PATH" status --porcelain 2>/dev/null | wc -l)
  if [[ "$changes" -eq 0 ]]; then echo "Vault clean."; return 0; fi

  git -C "$VAULT_PATH" add -A > /dev/null 2>&1 || { echo "ERROR: git add failed."; return 1; }
  git -C "$VAULT_PATH" commit -m "sync: $(date +%Y-%m-%d_%H:%M)" > /dev/null 2>&1 \
    || { echo "ERROR: git commit failed."; return 1; }
  echo "Committed $changes file(s)."
  mkdir -p "$VAULT_PATH/history"
  echo "{\"ts\":\"$(date -Iseconds)\",\"files\":$changes}" >> "$VAULT_PATH/history/sync-log.jsonl"

  local remote; remote=$(git -C "$VAULT_PATH" remote get-url origin 2>/dev/null || true)
  if [[ -z "$remote" ]]; then
    echo "No remote. Local commit only."
  else
    # Se valida el destino EFECTIVO de la publicación (pushurl y reescrituras
    # url.*.pushInsteadOf incluidos), no solo la URL de lectura.
    local purl pushed_ok=1
    purl=$(git -C "$VAULT_PATH" remote get-url --push --all origin 2>/dev/null || true)
    [[ -z "$purl" ]] && pushed_ok=0
    while IFS= read -r u; do
      { [[ -n "$u" ]] && remote_approved "$u"; } || pushed_ok=0
    done <<< "$purl"
    if [[ "$pushed_ok" -ne 1 ]]; then
      echo "ERROR: remote no aprobado, no se publica N3. Aprueba con VAULT_APPROVED_REMOTE o ~/.savia/personal-vault-approved-remote."
      return 1
    fi
    git -C "$VAULT_PATH" push origin HEAD 2>/dev/null && echo "Pushed to $purl" || echo "WARNING: Push failed."
  fi
}

# ── Status ────────────────────────────────────────────────────────────────────
do_status() {
  if ! vault_exists; then echo "No vault at $VAULT_PATH. Run: vault.sh init"; return 1; fi
  echo "Vault: $VAULT_PATH"

  local ok=0 total=0 slug=""
  slug=$(read_active_slug) || slug=""
  [[ -n "$slug" ]] && { total=$((total+1)); junction_ok "$WORKSPACE_ROOT/.claude/profiles/users/$slug" && ok=$((ok+1)); }
  total=$((total+1)); junction_ok "$WORKSPACE_ROOT/.claude/instincts" && ok=$((ok+1))
  echo "Junctions: $ok/$total valid"

  local changes; changes=$(git -C "$VAULT_PATH" status --porcelain 2>/dev/null | wc -l)
  echo "Uncommitted: $changes file(s)"
  echo "Last commit: $(git -C "$VAULT_PATH" log -1 --format="%ci" 2>/dev/null || echo "never")"

  local remote; remote=$(git -C "$VAULT_PATH" remote get-url origin 2>/dev/null || true)
  echo "Remote: ${remote:-not configured}"
  echo "Size: $(du -sh "$VAULT_PATH" 2>/dev/null | cut -f1)"
}

# ── Restore ───────────────────────────────────────────────────────────────────
# Orden: clonar a un temporal hermano, validar, moverlo a $VAULT_PATH y solo
# entonces apartar perfil e instincts y enlazarlos. Si cualquier paso falla se
# deshacen los enlaces y apartados hechos y se retira el clon: el local
# queda como estaba y el reintento no choca con "Vault exists".
_RB_NAMES=(); _RB_DSTS=(); _RB_DIR=""

do_restore() {
  local remote_url="${1:-}"
  [[ -z "$remote_url" ]] && { echo "Usage: vault.sh restore <url>"; return 1; }
  vault_exists && { echo "ERROR: Vault exists. Remove first."; return 1; }
  [[ -e "$VAULT_PATH" ]] && { echo "ERROR: $VAULT_PATH exists. Remove first."; return 1; }
  local slug junctions=0
  slug=$(read_active_slug) || return 1

  mkdir -p "$(dirname "$VAULT_PATH")"
  local tmp="$VAULT_PATH.tmp.$$"
  git clone "$remote_url" "$tmp" 2>&1 || { _rb_rm "$tmp"; echo "ERROR: clone failed; nothing replaced."; return 1; }

  local tmp_real; tmp_real="$(realpath -- "$tmp")"
  if [[ -n "$slug" ]]; then
    if [[ -L "$tmp/profile" || ! -d "$tmp/profile" || "$(realpath -- "$tmp/profile")" != "$tmp_real/profile" ]]; then
      _rb_rm "$tmp"; echo "ERROR: vault sin profile/ valido (ausente o symlink); local intacto, clon retirado."; return 1
    fi
  fi
  if [[ -L "$tmp/instincts" || ! -d "$tmp/instincts" || "$(realpath -- "$tmp/instincts")" != "$tmp_real/instincts" ]]; then
    _rb_rm "$tmp"; echo "ERROR: vault sin instincts/ valido (ausente o symlink); local intacto, clon retirado."; return 1
  fi
  # Sin enlaces DENTRO de profile/ e instincts/: un symlink interno apuntaria
  # a una ruta externa y entraria en el perfil local (fail-closed).
  if [[ -n "$slug" ]] && ! tree_has_no_links "$tmp/profile"; then
    _rb_rm "$tmp"; echo "ERROR: enlace simbolico dentro de profile/ (o no se pudo comprobar); local intacto, clon retirado."; return 1
  fi
  if ! tree_has_no_links "$tmp/instincts"; then
    _rb_rm "$tmp"; echo "ERROR: enlace simbolico dentro de instincts/ (o no se pudo comprobar); local intacto, clon retirado."; return 1
  fi
  # Confirmación explícita antes de apartar los originales (fail-closed: sin
  # respuesta «si» no se toca nada).
  local ptarget="" itarget="$WORKSPACE_ROOT/.claude/instincts" answer=""
  [[ -n "$slug" ]] && ptarget="$WORKSPACE_ROOT/.claude/profiles/users/$slug"
  echo "Restore apartará (copia en $VAULT_PATH.restore-bak.*) y sustituirá por el vault:"
  [[ -n "$ptarget" && ( -e "$ptarget" || -L "$ptarget" ) ]] && echo "  $ptarget"
  [[ -e "$itarget" || -L "$itarget" ]] && echo "  $itarget"
  echo -n "Escribe 'si' para continuar: "; read -r answer || true
  if [[ "$answer" != "si" ]]; then
    _rb_rm "$tmp"; echo "Abortado. No se modificó nada."; return 1
  fi
  mv "$tmp" "$VAULT_PATH" || { _rb_rm "$tmp"; echo "ERROR: no se pudo colocar el vault."; return 1; }

  # Las copias van FUERA del repo (junto al vault): son datos N3.
  _RB_NAMES=(); _RB_DSTS=(); _RB_DIR="$VAULT_PATH.restore-bak.$$"
  if [[ -n "$slug" ]]; then
    _restore_link "$VAULT_PATH/profile" "$WORKSPACE_ROOT/.claude/profiles/users/$slug" profile \
      && junctions=$((junctions+1)) || { _restore_abort; return 1; }
  fi
  _restore_link "$VAULT_PATH/instincts" "$WORKSPACE_ROOT/.claude/instincts" instincts \
    && junctions=$((junctions+1)) || { _restore_abort; return 1; }
  [[ -d "$_RB_DIR" ]] && echo "Respaldo del original: $_RB_DIR"
  echo "Restored: $VAULT_PATH | Junctions: $junctions"
}

# Aparta lo que haya en $dst (directorio o enlace) a $_RB_DIR/<name> y crea el
# enlace. Registra el paso para poder deshacerlo.
_restore_link() {
  local src="$1" dst="$2" name="$3"
  # Se registra DESPUES de apartar: si el mv falla, el original sigue en $dst
  # y el rollback no debe tocarlo (solo borra enlaces creados por esta ejecucion).
  if [[ -e "$dst" || -L "$dst" ]]; then
    mkdir -p "$_RB_DIR" && mv "$dst" "$_RB_DIR/$name" || { echo "ERROR: no se pudo apartar $dst; intacto."; return 1; }
  fi
  _RB_NAMES+=("$name"); _RB_DSTS+=("$dst")
  if ! create_junction "$src" "$dst" || ! junction_ok "$dst"; then
    echo "ERROR: no se pudo enlazar $dst."
    return 1
  fi
  return 0
}

# Deshace en orden inverso: quita los enlaces creados aqui, devuelve los
# originales a su sitio y retira el clon.
_restore_abort() {
  local i dst name
  for ((i=${#_RB_NAMES[@]}-1; i>=0; i--)); do
    name="${_RB_NAMES[$i]}"; dst="${_RB_DSTS[$i]}"
    [[ -L "$dst" ]] && command rm -f "$dst"
    if [[ -e "$_RB_DIR/$name" || -L "$_RB_DIR/$name" ]]; then mv "$_RB_DIR/$name" "$dst"; fi
  done
  rmdir "$_RB_DIR" 2>/dev/null || true
  _rb_rm "$VAULT_PATH"
  echo "Restore deshecho: originales restaurados, clon retirado."
}

# Borrado recursivo contenido (L13): solo bajo el directorio padre del vault.
_rb_rm() {
  # shellcheck source=lib/path-contain.sh
  source "$(dirname -- "${BASH_SOURCE[0]}")/lib/path-contain.sh"
  safe_rm_rf "$(dirname -- "$VAULT_PATH")" "$1" || echo "WARNING: no se pudo retirar $1; retíralo a mano."
}

# ── Export ────────────────────────────────────────────────────────────────────
do_export() {
  vault_exists || { echo "ERROR: No vault"; return 1; }
  local dest="${1:-$HOME/pm-vault-export.enc}"
  local PASSPHRASE=""
  echo "Passphrase (will NOT be stored):"; read -rs PASSPHRASE || true; echo
  [[ -z "$PASSPHRASE" ]] && { echo "ERROR: Empty passphrase."; return 1; }

  # La passphrase va por fd 3, nunca por argv; la salida parcial se descarta.
  local tmp="$dest.tmp.$$"
  if ! (umask 077; tar czf - -C "$(dirname "$VAULT_PATH")" "$(basename "$VAULT_PATH")" \
      | openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass fd:3 -out "$tmp" 3<<<"$PASSPHRASE" 2>/dev/null) \
      || [[ ! -s "$tmp" ]]; then
    rm -f -- "$tmp"; unset PASSPHRASE
    echo "ERROR: export failed."; return 1
  fi
  mv -f -- "$tmp" "$dest"

  echo "Exported: $dest ($(du -sh "$dest" 2>/dev/null | cut -f1), AES-256-CBC)"
}
