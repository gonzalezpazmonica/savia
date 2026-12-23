#!/bin/bash
# backup.sh — Backup cifrado de datos locales a NextCloud/GDrive
# Uso: bash scripts/backup.sh {now|restore|auto-on|auto-off|status}
#
# Cifra y sube perfiles, configs, PATs a NextCloud (WebDAV) o Google Drive.
# Rotación: máx 7 backups.

set -euo pipefail
umask 077

# ── Constantes ──────────────────────────────────────────────────────
WORKSPACE_DIR="${PM_WORKSPACE_ROOT:-$HOME/claude}"
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPTS_DIR/savia-compat.sh"
source "$SCRIPTS_DIR/lib/path-contain.sh"
CONFIG_DIR="$HOME/.pm-workspace"
BACKUP_CONFIG="$CONFIG_DIR/backup-config"
BACKUP_DIR="$CONFIG_DIR/backups"
MAX_BACKUPS=7

# ── Colores ─────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${BLUE}ℹ${NC}  $1"; }
log_ok()    { echo -e "${GREEN}✅${NC} $1"; }
log_warn()  { echo -e "${YELLOW}⚠️${NC}  $1"; }
log_error() { echo -e "${RED}❌${NC} $1"; }

# ── Config helpers ──────────────────────────────────────────────────
ensure_config() {
  mkdir -p "$CONFIG_DIR" "$BACKUP_DIR"
  if [ ! -f "$BACKUP_CONFIG" ]; then
    printf "auto_backup=false\nlast_backup=0\ncloud_type=none\nnextcloud_url=\nnextcloud_user=\n" > "$BACKUP_CONFIG"
  fi
}

read_config() {
  local key="$1"
  portable_read_config "$key" "$BACKUP_CONFIG"
}

write_config() {
  local key="$1"
  local value="$2"
  if grep -q "^${key}=" "$BACKUP_CONFIG" 2>/dev/null; then
    portable_sed_i "s|^${key}=.*|${key}=${value}|" "$BACKUP_CONFIG"
  else
    echo "${key}=${value}" >> "$BACKUP_CONFIG"
  fi
  chmod 600 "$BACKUP_CONFIG"
}

# ── Qué respaldar ──────────────────────────────────────────────────
# Solo raíces autorizadas (workspace o $HOME), comprobadas sobre la ruta
# real: un enlace se archiva por los ficheros a los que apunta, y si apunta
# fuera de las raíces se rechaza. copy_tree repite la comprobación en cada
# enlace anidado.
path_authorized() {
  local real
  real=$(realpath -e -- "$1" 2>/dev/null) || return 1
  case "$real" in
    "$(realpath -m -- "$WORKSPACE_DIR")"/*|"$(realpath -m -- "$HOME")"/*) return 0 ;;
    *) return 1 ;;
  esac
}

# Salida: una ruta por NUL (admite espacios).
get_backup_paths() {
  local paths=()

  # Perfiles de usuario activo
  local active_user="$WORKSPACE_DIR/.claude/profiles/active-user.md"
  if [ -f "$active_user" ]; then
    paths+=("$active_user")
    local slug
    slug=$(portable_yaml_field "active_slug" "$active_user")
    if [ -n "$slug" ] && [ -d "$WORKSPACE_DIR/.claude/profiles/users/$slug" ]; then
      paths+=("$WORKSPACE_DIR/.claude/profiles/users/$slug")
    fi
  fi

  # Config local
  [ -f "$WORKSPACE_DIR/CLAUDE.local.md" ] && paths+=("$WORKSPACE_DIR/CLAUDE.local.md")
  [ -f "$WORKSPACE_DIR/decision-log.md" ] && paths+=("$WORKSPACE_DIR/decision-log.md")
  [ -f "$WORKSPACE_DIR/.claude/rules/pm-config.local.md" ] && paths+=("$WORKSPACE_DIR/.claude/rules/pm-config.local.md")

  # PAT (opcional)
  [ -f "$HOME/.azure/devops-pat" ] && paths+=("$HOME/.azure/devops-pat")

  # Update config
  [ -f "$CONFIG_DIR/update-config" ] && paths+=("$CONFIG_DIR/update-config")

  local p
  for p in "${paths[@]}"; do
    if path_authorized "$p"; then
      printf '%s\0' "$p"
    else
      log_error "Ruta fuera de las raíces autorizadas, omitida: $p" >&2
    fi
  done
}

# ── Copiar al staging ──────────────────────────────────────────────
# Recorre entrada a entrada: un enlace colgante, fuera de las raíces, en bucle
# o hacia las propias copias se omite con aviso, sin perder el resto.
# Args: origen destino [directorios reales ya abiertos]. Requiere dotglob y nullglob.
copy_tree() {
  local src="$1" dest="$2" real backups seen entry
  shift 2
  if [ -L "$src" ]; then
    if [ ! -e "$src" ]; then
      log_warn "Enlace colgante, omitido: $src"
      return 0
    fi
    if ! path_authorized "$src"; then
      log_warn "Enlace fuera de las raíces autorizadas, omitido: $src"
      return 0
    fi
  fi
  if [ ! -d "$src" ]; then
    cp -RLp -- "$src" "$dest"
    return
  fi

  real=$(realpath -e -- "$src")
  backups=$(realpath -m -- "$BACKUP_DIR")
  if [[ "$real/" == "$backups/"* || "$backups/" == "$real/"* ]]; then
    log_warn "Contiene las propias copias, omitido: $src"
    return 0
  fi
  for seen in "$@"; do
    if [ "$seen" = "$real" ]; then
      log_warn "Enlace en bucle, omitido: $src"
      return 0
    fi
  done
  # Un directorio ilegible daría una copia incompleta en silencio.
  if [ ! -r "$src" ] || [ ! -x "$src" ]; then
    log_error "Directorio sin permiso de lectura: $src"
    return 1
  fi
  mkdir -p -- "$dest"
  for entry in "$src"/*; do
    copy_tree "$entry" "$dest/${entry##*/}" "$@" "$real"
  done
}

# ── Cifrar ──────────────────────────────────────────────────────────
# Escribe en un temporal, verifica que descifra y lista, y publica sin
# pisar nada. El nombre final puede llevar sufijo _N si ya existía y queda
# en BACKUP_PUBLISHED.
BACKUP_PUBLISHED=""
do_encrypt() {
  local source_dir="$1"
  local output_file="$2"
  local passphrase="$3"
  local tmp="${output_file}.tmp.$$"

  if [ -z "$passphrase" ]; then
    log_error "Passphrase vacía"
    return 1
  fi

  if ! { tar czf - -C "$(dirname "$source_dir")" "$(basename "$source_dir")" | \
      BK_PASS="$passphrase" openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 \
      -pass env:BK_PASS -out "$tmp"; } 2>/dev/null; then
    rm -f "$tmp"
    log_error "Error al cifrar (tar u openssl fallaron)"
    return 1
  fi

  # Verificación: debe descifrar y contener al menos un fichero
  local n
  n=$(BK_PASS="$passphrase" openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
      -pass env:BK_PASS -in "$tmp" 2>/dev/null | tar tzf - 2>/dev/null | grep -vc '/$' || true)
  if [ "${n:-0}" -lt 1 ]; then
    rm -f "$tmp"
    log_error "El archivo cifrado no supera la verificación (vacío o ilegible)"
    return 1
  fi

  local final="$output_file" k=0
  until ln "$tmp" "$final" 2>/dev/null; do
    k=$((k + 1))
    final="${output_file%.enc}_${k}.enc"
    if [ "$k" -gt 100 ]; then rm -f "$tmp"; log_error "No se pudo reservar nombre"; return 1; fi
  done
  rm -f "$tmp"
  BACKUP_PUBLISHED="$final"
  log_ok "Cifrado: $(basename "$final") ($(du -h "$final" | cut -f1))"
  return 0
}

# ── Descifrar ─────────────────────────────────────────────────────
do_decrypt() {
  local input_file="$1"
  local output_dir="$2"
  local passphrase="$3"

  mkdir -p "$output_dir"
  if ! { BK_PASS="$passphrase" openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
      -pass env:BK_PASS -in "$input_file" | tar xzf - -C "$output_dir"; } 2>/dev/null; then
    log_error "Error al descifrar (¿passphrase incorrecta?)"
    return 1
  fi
  log_ok "Descifrado en: $output_dir"
  return 0
}

# ── Subir a NextCloud (WebDAV) ──────────────────────────────────────
upload_nextcloud() {
  local file="$1"
  local nc_url
  nc_url=$(read_config "nextcloud_url")
  local nc_user
  nc_user=$(read_config "nextcloud_user")
  local nc_pass
  nc_pass=$(read_config "nextcloud_pass")

  if [ -z "$nc_url" ] || [ -z "$nc_user" ]; then
    log_error "NextCloud no configurado. Ejecuta: backup.sh config nextcloud URL USER"
    return 1
  fi

  local remote_path="$nc_url/remote.php/dav/files/$nc_user/pm-workspace-backups/$(basename "$file")"
  log_info "Subiendo a NextCloud: $(basename "$file")..."

  # Credenciales por stdin (no en argv)
  # En el formato de config de curl, \ y " dentro de comillas se escapan con \.
  local creds esc_user esc_pass
  esc_user="${nc_user//\\/\\\\}"; esc_user="${esc_user//\"/\\\"}"
  esc_pass="${nc_pass//\\/\\\\}"; esc_pass="${esc_pass//\"/\\\"}"
  creds=$(printf 'user = "%s:%s"\n' "$esc_user" "$esc_pass")

  # Crear directorio si no existe (405 si ya existe: se ignora)
  printf '%s\n' "$creds" | curl -sS -K - -o /dev/null -X MKCOL \
    "$nc_url/remote.php/dav/files/$nc_user/pm-workspace-backups/" 2>/dev/null || true

  local code
  code=$(printf '%s\n' "$creds" | curl -sS -K - -o /dev/null -w '%{http_code}' \
    -T "$file" "$remote_path" 2>/dev/null) || code="000"
  case "$code" in
    2??) log_ok "Subido a NextCloud (HTTP $code)" ;;
    *)   log_error "Error al subir a NextCloud (HTTP $code)"; return 1 ;;
  esac
}

# ── Rotación ────────────────────────────────────────────────────────
rotate_backups() {
  local count
  count=$(find "$BACKUP_DIR" -name "pm-backup-*.enc" -type f 2>/dev/null | wc -l)
  if [ "$count" -gt "$MAX_BACKUPS" ]; then
    local to_delete=$((count - MAX_BACKUPS))
    # FIX: Redirect from temp file instead of pipe to avoid subshell losing variables
    local temp_file="$BACKUP_DIR/rotate_list.tmp"
    find "$BACKUP_DIR" -name "pm-backup-*.enc" -type f 2>/dev/null | \
      sort | head -n "$to_delete" > "$temp_file"
    while read -r f; do
      rm -f "$f"
      log_info "Rotación: eliminado $(basename "$f")"
    done < "$temp_file"
    rm -f "$temp_file"
  fi
}

# ── Backup ahora ───────────────────────────────────────────────────
do_now() {
  ensure_config

  log_info "Preparando backup..."

  STAGING="$BACKUP_DIR/staging-$$"
  local staging="$STAGING"
  # Limpieza garantizada (el staging contiene datos sin cifrar)
  trap '[ -n "${STAGING:-}" ] && safe_rm_rf "$BACKUP_DIR" "$STAGING"' EXIT INT TERM HUP
  mkdir -p "$staging/data"

  local paths=() path
  while IFS= read -r -d '' path; do paths+=("$path"); done < <(get_backup_paths)

  local file_count=0
  shopt -s dotglob nullglob
  for path in "${paths[@]+"${paths[@]}"}"; do
    if [ -e "$path" ]; then
      # Se archiva el contenido efectivo, no el enlace
      copy_tree "$path" "$staging/data/${path##*/}"
      file_count=$((file_count + 1))
    fi
  done
  shopt -u dotglob nullglob

  local real_files
  real_files=$(find "$staging/data" -type f | wc -l)
  if [ "$file_count" -eq 0 ] || [ "$real_files" -eq 0 ]; then
    log_error "No hay ficheros para respaldar: no se crea backup"
    return 1
  fi

  log_info "Ficheros recopilados: $real_files"

  # Manifiesto SHA256: rutas relativas (el staging ya no existe al restaurar) y
  # sin autolistarse; un MANIFEST.sha256 anidado es un fichero más.
  (cd "$staging/data" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} +) \
    > "$staging/data/MANIFEST.sha256"

  local timestamp
  timestamp=$(date +%Y%m%d-%H%M%S)
  local backup_file="$BACKUP_DIR/pm-backup-$timestamp.enc"

  # Passphrase: nunca vacía; si ya hay hash guardado, debe coincidir
  local passphrase="" passphrase_confirm="" hash stored_hash
  stored_hash=$(read_config "passphrase_hash")
  if [ -z "$stored_hash" ]; then
    log_info "Primera vez: define una passphrase para cifrar el backup."
    log_info "IMPORTANTE: guárdala en un lugar seguro — sin ella no podrás restaurar."
    echo -n "Passphrase: "
    read -rs passphrase || true
    echo ""
    echo -n "Confirma: "
    read -rs passphrase_confirm || true
    echo ""
    if [ -z "$passphrase" ]; then
      log_error "La passphrase no puede estar vacía"
      return 1
    fi
    if [ "$passphrase" != "$passphrase_confirm" ]; then
      log_error "Las passphrases no coinciden"
      return 1
    fi
    hash=$(printf '%s' "$passphrase" | sha256sum | cut -d' ' -f1)
    write_config "passphrase_hash" "$hash"
  else
    echo -n "Passphrase: "
    read -rs passphrase || true
    echo ""
    if [ -z "$passphrase" ]; then
      log_error "La passphrase no puede estar vacía"
      return 1
    fi
    hash=$(printf '%s' "$passphrase" | sha256sum | cut -d' ' -f1)
    if [ "$hash" != "$stored_hash" ]; then
      log_error "Passphrase distinta de la original: no se crea backup (cifraría con otra clave)"
      return 1
    fi
  fi

  # Cifrar y publicar; solo después se rota
  if ! do_encrypt "$staging/data" "$backup_file" "$passphrase"; then
    return 1
  fi
  backup_file="$BACKUP_PUBLISHED"
  write_config "last_backup" "$(date +%s)"
  write_config "last_backup_file" "$backup_file"
  rotate_backups
  log_ok "Backup local completado: $backup_file"

  # Remoto: estado separado del local (código 3 si la copia local está bien
  # pero la subida falla)
  local cloud_type
  cloud_type=$(read_config "cloud_type")
  if [ "$cloud_type" = "nextcloud" ]; then
    if ! upload_nextcloud "$backup_file"; then
      log_warn "Copia local correcta; la copia remota NO se hizo"
      return 3
    fi
  elif [ "$cloud_type" = "gdrive" ]; then
    log_info "Google Drive: usa el MCP connector para subir $backup_file"
  fi
  return 0
}

# ── Verificar integridad ───────────────────────────────────────────
# Falla ante cualquier discrepancia y nombra los ficheros afectados.
# Los backups anteriores guardaban rutas absolutas del staging
# (.../staging-PID/data/x) y el manifiesto se listaba a sí mismo: se traducen.
# Se recalculan las líneas y se comparan enteras, sin "sha256sum -c": uutils
# no admite ahí los nombres escapados (línea que empieza por "\").
verify_manifest() {
  local dir="$1"
  if [ ! -f "$dir/MANIFEST.sha256" ]; then
    log_error "Falta MANIFEST.sha256: no se puede comprobar ningún fichero."
    log_error "backup.sh lo ha escrito siempre: la copia está incompleta o no la generó él."
    return 1
  fi

  local entries actual bad
  local text_mode='s/^\(\\\{0,1\}[0-9a-f]\{64\}\) \*/\1  /'
  entries=$(sed \
    -e 's#^\(\\\{0,1\}[0-9a-f]\{64\} [ *]\)/.*/\.pm-workspace/backups/staging-[0-9]\{1,\}/data/#\1./#' \
    -e "$text_mode" \
    -e '\#^[0-9a-f]\{64\}  \./MANIFEST\.sha256$#d' "$dir/MANIFEST.sha256")
  if [ -z "$entries" ] || grep -qv '^\\\{0,1\}[0-9a-f]\{64\}  \./' <<< "$entries"; then
    log_error "MANIFEST.sha256 vacío o con formato inválido."
    return 1
  fi
  actual=$(cd "$dir" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} + |
    sed "$text_mode")

  # Alterados, ausentes (o que ya no son ficheros) y sobrantes.
  bad=$(LC_ALL=C comm -3 <(printf '%s\n' "$entries" | LC_ALL=C sort) \
    <(printf '%s\n' "$actual" | LC_ALL=C sort) |
    sed 's/^\t//; s/^\\\{0,1\}[0-9a-f]\{64\}  //; s#^\./##' | LC_ALL=C sort -u)

  [ -z "$bad" ] && return 0
  log_error "Ficheros que no coinciden con el manifiesto:"
  printf '%s\n' "$bad" | sed 's/^/  /'
  return 1
}

# ── Restaurar ──────────────────────────────────────────────────────
# Lo descifrado a medias es texto en claro: se borra si la restauración falla
# o se interrumpe.
discard_restore() {
  trap - EXIT INT TERM HUP
  if safe_rm_rf "$BACKUP_DIR" "$RESTORE_DIR"; then
    log_info "Borrados los datos parciales de esta restauración."
  else
    log_error "No se pudieron borrar los datos parciales sin cifrar: bórralos a mano en $RESTORE_DIR/"
  fi
  log_info "La copia cifrada no se ha tocado: puedes reintentar."
}

do_restore() {
  ensure_config

  # Buscar último backup
  local latest
  latest=$(find "$BACKUP_DIR" -name "pm-backup-*.enc" -type f 2>/dev/null | sort -r | head -1)

  if [ -z "$latest" ]; then
    log_error "No hay backups disponibles en $BACKUP_DIR"
    log_info "Si tienes un backup en la nube, descárgalo primero a $BACKUP_DIR"
    return 1
  fi

  log_info "Último backup: $(basename "$latest")"
  log_info "Tamaño: $(du -h "$latest" | cut -f1)"

  local passphrase=""
  echo -n "Passphrase: "
  read -rs passphrase || true
  echo ""
  if [ -z "$passphrase" ]; then
    log_error "La passphrase no puede estar vacía"
    return 1
  fi

  # Directorio nuevo: restos de otra restauración contarían como sobrantes,
  # y si algo falla solo se borra lo creado por esta ejecución.
  local restore_dir
  restore_dir=$(mktemp -d "$BACKUP_DIR/restore-XXXXXX")
  RESTORE_DIR="$restore_dir"
  trap 'discard_restore' EXIT
  trap 'discard_restore; exit 129' HUP
  trap 'discard_restore; exit 130' INT
  trap 'discard_restore; exit 143' TERM
  if ! do_decrypt "$latest" "$restore_dir" "$passphrase"; then
    discard_restore
    return 1
  fi
  # Descifrado entero: desde aquí se conserva aunque se interrumpa.
  trap - EXIT INT TERM HUP

  log_info "Verificando SHA256..."
  if ! verify_manifest "$restore_dir/data"; then
    log_error "La restauración ha fallado: integridad no comprobada."
    log_info "Lo descifrado se conserva en $restore_dir/ para rescatarlo a mano; no lo des por bueno."
    return 1
  fi
  log_ok "Integridad verificada"

  # El manifiesto solo lista ficheros: un enlace no se verifica, pero tampoco
  # invalida la copia (cp -rp conserva los que hubiera en el origen).
  local links
  links=$(cd "$restore_dir/data" && find . -type l | sed 's#^\./#  #')
  if [ -n "$links" ]; then
    log_warn "Enlaces simbólicos en la copia, no verificados (revísalos antes de copiar):"
    printf '%s\n' "$links"
  fi

  log_info "Ficheros restaurados en: $restore_dir/data/"
  log_info "Revisa y copia manualmente a sus ubicaciones originales."
  find "$restore_dir/data" -type f -not -name "MANIFEST.sha256" | while read -r f; do
    echo "  ${f#"$restore_dir"/data/}"
  done
  return 0
}

# ── Auto backup on/off ─────────────────────────────────────────────
do_auto_on() {
  ensure_config
  write_config "auto_backup" "true"
  log_ok "Auto-backup activado"
  log_info "Savia te recordará hacer backup al inicio de sesión si hace más de 24h"
}

do_auto_off() {
  ensure_config
  write_config "auto_backup" "false"
  log_ok "Auto-backup desactivado"
}

# ── Status ──────────────────────────────────────────────────────────
do_status() {
  ensure_config

  echo -e "${CYAN}━━━ Backup Status ━━━${NC}"
  echo ""

  local auto
  auto=$(read_config "auto_backup")
  echo -e "  Auto-backup:   ${auto:-false}"

  local last
  last=$(read_config "last_backup")
  if [ -n "$last" ] && [ "$last" != "0" ]; then
    local last_date
    last_date=$(date -d "@$last" '+%Y-%m-%d %H:%M' 2>/dev/null || date -r "$last" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "unknown")
    echo -e "  Último backup: $last_date"
  else
    echo -e "  Último backup: ${RED}nunca${NC}"
  fi

  local cloud
  cloud=$(read_config "cloud_type")
  echo -e "  Cloud:         ${cloud:-none}"

  local count
  count=$(find "$BACKUP_DIR" -name "pm-backup-*.enc" -type f 2>/dev/null | wc -l)
  echo -e "  Backups locales: $count/$MAX_BACKUPS"

  if [ "$count" -gt 0 ]; then
    echo ""
    echo -e "  ${CYAN}Backups disponibles:${NC}"
    find "$BACKUP_DIR" -name "pm-backup-*.enc" -type f 2>/dev/null | sort -r | while read -r f; do
      echo "    $(basename "$f") ($(du -h "$f" | cut -f1))"
    done
  fi
}

# ── Config cloud ────────────────────────────────────────────────────
do_config() {
  local provider="${1:-help}"
  shift || true

  case "$provider" in
    nextcloud)
      local url="${1:?Uso: backup.sh config nextcloud URL USER}"
      local user="${2:?Uso: backup.sh config nextcloud URL USER}"
      ensure_config
      write_config "cloud_type" "nextcloud"
      write_config "nextcloud_url" "$url"
      write_config "nextcloud_user" "$user"
      echo -n "NextCloud password: "
      read -rs nc_pass
      echo ""
      write_config "nextcloud_pass" "$nc_pass"
      log_ok "NextCloud configurado: $url (usuario: $user)"
      ;;
    gdrive)
      ensure_config
      write_config "cloud_type" "gdrive"
      log_ok "Google Drive configurado (usa MCP connector para subir)"
      ;;
    none)
      ensure_config
      write_config "cloud_type" "none"
      log_ok "Cloud desactivado — solo backups locales"
      ;;
    *)
      echo "Configurar proveedor cloud para backup"
      echo ""
      echo "Uso: backup.sh config {nextcloud|gdrive|none} [args]"
      echo ""
      echo "  nextcloud URL USER — Configurar NextCloud (WebDAV)"
      echo "  gdrive             — Configurar Google Drive (MCP)"
      echo "  none               — Solo backups locales"
      ;;
  esac
}

# ── Main ────────────────────────────────────────────────────────────
main() {
  local cmd="${1:-help}"
  shift || true

  case "$cmd" in
    now)      do_now ;;
    restore)  do_restore ;;
    auto-on)  do_auto_on ;;
    auto-off) do_auto_off ;;
    status)   do_status ;;
    config)   do_config "$@" ;;
    help|*)
      echo "backup.sh — Backup cifrado de datos locales"
      echo ""
      echo "Uso: bash scripts/backup.sh {comando} [args]"
      echo ""
      echo "Comandos:"
      echo "  now                — Backup inmediato (cifrar + subir)"
      echo "  restore            — Restaurar desde último backup"
      echo "  auto-on            — Activar recordatorio de backup"
      echo "  auto-off           — Desactivar recordatorio"
      echo "  status             — Estado del backup"
      echo "  config {provider}  — Configurar NextCloud/GDrive"
      echo "  help               — Esta ayuda"
      ;;
  esac
}

main "$@"
