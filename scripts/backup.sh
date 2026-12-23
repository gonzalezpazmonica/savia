#!/bin/bash
# backup.sh — Backup cifrado de datos locales a NextCloud/GDrive
# Uso: bash scripts/backup.sh {now|restore|auto-on|auto-off|status}
#
# Cifra y sube perfiles, configs, PATs a NextCloud (WebDAV) o Google Drive.
# Rotación: máx 7 backups.

set -euo pipefail

# ── Constantes ──────────────────────────────────────────────────────
WORKSPACE_DIR="${PM_WORKSPACE_ROOT:-$HOME/claude}"
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPTS_DIR/savia-compat.sh"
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
}

# ── Qué respaldar ──────────────────────────────────────────────────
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

  echo "${paths[@]}"
}

# ── Cifrar ──────────────────────────────────────────────────────────
do_encrypt() {
  local source_dir="$1"
  local output_file="$2"
  local passphrase="$3"

  local -a rc
  # errexit fuera un instante: hay que leer PIPESTATUS, no morir en el pipeline.
  set +e
  tar czf - -C "$(dirname "$source_dir")" "$(basename "$source_dir")" 2>/dev/null | \
    openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 \
    -pass "pass:$passphrase" -out "$output_file" 2>/dev/null
  rc=("${PIPESTATUS[@]}")
  set -e

  # Éxito solo si tar Y openssl terminaron bien y la salida no está vacía.
  # Un .enc parcial nunca se conserva como backup válido.
  if [ "${rc[0]}" -eq 0 ] && [ "${rc[1]}" -eq 0 ] && [ -s "$output_file" ]; then
    log_ok "Cifrado: $(basename "$output_file") ($(du -h "$output_file" | cut -f1))"
    return 0
  else
    rm -f "$output_file"
    log_error "Error al cifrar (tar=${rc[0]} openssl=${rc[1]})"
    return 1
  fi
}

# ── Descifrar ─────────────────────────────────────────────────────
do_decrypt() {
  local input_file="$1"
  local output_dir="$2"
  local passphrase="$3"

  mkdir -p "$output_dir"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 \
    -pass "pass:$passphrase" -in "$input_file" 2>/dev/null | \
    tar xzf - -C "$output_dir" 2>/dev/null

  if [ $? -eq 0 ]; then
    log_ok "Descifrado en: $output_dir"
    return 0
  else
    log_error "Error al descifrar (¿passphrase incorrecta?)"
    return 1
  fi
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

  # Crear directorio si no existe
  curl -s -u "$nc_user:$nc_pass" -X MKCOL \
    "$nc_url/remote.php/dav/files/$nc_user/pm-workspace-backups/" 2>/dev/null || true

  # El código de salida de curl no basta: un HTTP 4xx/5xx sale con 0 sin --fail.
  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" -u "$nc_user:$nc_pass" \
    -T "$file" "$remote_path" 2>/dev/null) || http_code="000"
  case "$http_code" in
    2[0-9][0-9])
      log_ok "Subido a NextCloud"
      ;;
    *)
      log_error "Error al subir a NextCloud (HTTP $http_code)"
      return 1
      ;;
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

  # Recopilar ficheros
  local staging="$BACKUP_DIR/staging-$$"
  mkdir -p "$staging/data"

  local backup_paths
  backup_paths=$(get_backup_paths)
  local file_count=0

  for path in $backup_paths; do
    if [ -e "$path" ]; then
      # FIX: Add -p flag to preserve permissions when copying
      cp -rp "$path" "$staging/data/"
      file_count=$((file_count + 1))
    fi
  done

  if [ "$file_count" -eq 0 ]; then
    log_warn "No hay ficheros para respaldar"
    rm -rf "$staging"
    return 0
  fi

  log_info "Ficheros recopilados: $file_count"

  # Generar SHA256 manifest
  # Rutas relativas y sin autolistarse: el staging ya no existe al restaurar.
  (cd "$staging/data" && find . -type f ! -path ./MANIFEST.sha256 -exec sha256sum {} +) \
    > "$staging/data/MANIFEST.sha256"

  # Timestamp
  local timestamp
  timestamp=$(date +%Y%m%d-%H%M%S)
  local backup_file="$BACKUP_DIR/pm-backup-$timestamp.enc"

  # Pedir passphrase (o usar la guardada)
  local passphrase
  passphrase=$(read_config "passphrase_hash")
  if [ -z "$passphrase" ]; then
    log_info "Primera vez: define una passphrase para cifrar el backup."
    log_info "IMPORTANTE: guárdala en un lugar seguro — sin ella no podrás restaurar."
    echo -n "Passphrase: "
    read -rs passphrase
    echo ""
    echo -n "Confirma: "
    read -rs passphrase_confirm
    echo ""
    if [ "$passphrase" != "$passphrase_confirm" ]; then
      log_error "Las passphrases no coinciden"
      rm -rf "$staging"
      return 1
    fi
    # Guardar hash (no la passphrase en sí)
    local hash
    hash=$(echo -n "$passphrase" | sha256sum | cut -d' ' -f1)
    write_config "passphrase_hash" "$hash"
  else
    echo -n "Passphrase: "
    read -rs passphrase
    echo ""
    local hash
    hash=$(echo -n "$passphrase" | sha256sum | cut -d' ' -f1)
    # FIX: Compare computed hash to stored hash, not plaintext to hash
    stored_hash=$(read_config "passphrase_hash")
    if [ "$hash" != "$stored_hash" ]; then
      log_warn "Passphrase diferente a la original (hash no coincide)"
    fi
  fi

  # Cifrar
  if do_encrypt "$staging/data" "$backup_file" "$passphrase"; then
    write_config "last_backup" "$(date +%s)"
    write_config "last_backup_file" "$backup_file"
    rotate_backups

    # Subir a cloud si configurado
    local cloud_type upload_failed=0
    cloud_type=$(read_config "cloud_type")
    if [ "$cloud_type" = "nextcloud" ]; then
      upload_nextcloud "$backup_file" || upload_failed=1
    elif [ "$cloud_type" = "gdrive" ]; then
      log_info "Google Drive: usa el MCP connector para subir $backup_file"
    fi

    rm -rf "$staging"
    if [ "$upload_failed" -eq 1 ]; then
      log_warn "Backup local completado ($backup_file) pero NO subido a la nube"
      return 1
    fi
    log_ok "Backup completado: $backup_file"
  else
    rm -rf "$staging"
    return 1
  fi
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

  echo -n "Passphrase: "
  read -rs passphrase
  echo ""

  # Directorio nuevo: restos de otra restauración contarían como sobrantes.
  local restore_dir
  restore_dir=$(mktemp -d "$BACKUP_DIR/restore-XXXXXX")
  if ! do_decrypt "$latest" "$restore_dir" "$passphrase"; then
    if [ -n "$(find "$restore_dir" -type f -print -quit)" ]; then
      log_warn "Quedan datos parciales sin cifrar en $restore_dir/; bórralos si no vas a rescatarlos."
    fi
    return 1
  fi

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
    echo "  $(echo "$f" | sed "s|$restore_dir/data/||")"
  done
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
