#!/bin/bash
# savia-travel-ops.sh — Pack and init operations for savia-travel.sh
# Sourced by savia-travel.sh. Do not run directly.

# El padre de la ruta cuelga de la raíz sin atravesar ningún enlace simbólico.
# Solo builtins: ni realpath -m (no existe en macOS) ni un proceso por ruta.
travel_direct() {  # travel_direct <raíz resuelta> <ruta relativa>
  local rest="$2" path="$1"
  while [[ "$rest" == */* ]]; do
    path+="/${rest%%/*}"; rest="${rest#*/}"
    [[ ! -L "$path" ]] || return 1
  done
}

# Cada ruta que el tar puede crear, padres incluidos, una por línea.
travel_members() {  # travel_members <lista del tar>
  local member rel
  while IFS= read -r member; do
    [[ "$member" == */* ]] || continue
    rel="${member#*/}"; rel="${rel%/}"
    [[ -n "$rel" ]] || continue
    case "/$rel/" in *//*|*/../*|*/./*) continue ;; esac
    while :; do
      printf '%s\n' "$rel"
      [[ "$rel" == */* ]] || break
      rel="${rel%/*}"
    done
  done <<< "$1"
}

# Estado previo de cada ruta: 0 no existía, 1 existía, 2 existía a través de un
# enlace simbólico. Sin arrays asociativos: macOS trae bash 3.2.
travel_snapshot() {  # travel_snapshot <raíz resuelta> <lista del tar>; rellena TRAVEL_ENTRIES
  local rel state
  TRAVEL_ENTRIES=()
  while IFS= read -r rel; do
    if [[ ! -e "$1/$rel" && ! -L "$1/$rel" ]]; then state=0
    elif travel_direct "$1" "$rel"; then state=1
    else state=2
    fi
    TRAVEL_ENTRIES+=("$state$rel")
  done < <(travel_members "$2" | LC_ALL=C sort -u)
}

# Solo GNU tar admite pedir los nombres sin escapar.
travel_gnu_tar() { tar --quoting-style=literal --version >/dev/null 2>&1; }

travel_list() {  # travel_list <tar.gz>
  if travel_gnu_tar; then tar --quoting-style=literal -tzf "$1"
  else tar -tzf "$1"
  fi
}

# ¿La lista nombra exactamente lo que se extrae? Si no, no se puede afirmar que
# se haya borrado todo. GNU: un salto de línea parte el nombre (el listado
# escapado tiene menos líneas). Otros tar alteran los nombres raros con ? o \,
# o los dan en crudo (BusyBox): el trozo partido pierde el prefijo común.
travel_list_exact() {  # travel_list_exact <tar.gz> <lista del tar>
  if sed 's#^\./##' <<< "$2" | grep -qE '^/|//|(^|/)\.\.?(/|$)'; then return 1; fi
  if travel_gnu_tar; then
    [[ $(tar --quoting-style=literal -tzf "$1" | wc -l) == $(tar --quoting-style=escape -tzf "$1" | wc -l) ]]
  else
    # Por tubería: $(...) perdería la línea vacía de un salto final.
    ! grep -q '[?\\]' <<< "$2" &&
      tar -tzf "$1" | awk -F/ 'NR == 1 { p = $1 } NF < 2 || $1 != p { bad = 1 } END { exit bad }'
  fi
}

# Borra solo lo que ha creado esta ejecución: nada que ya existiera y nada
# fuera del destino. Los directorios, solo con rmdir (nunca recursivo).
travel_discard() {  # travel_discard <raíz resuelta> <destino ya existía: 0|1>
  local root="$1" state rel path rc=0 i
  # En orden inverso: los hijos antes que sus padres.
  for ((i = ${#TRAVEL_ENTRIES[@]} - 1; i >= 0; i--)); do
    state="${TRAVEL_ENTRIES[i]:0:1}"; rel="${TRAVEL_ENTRIES[i]:1}"
    path="$root/$rel"
    [[ "$state" != 1 && ( -e "$path" || -L "$path" ) ]] || continue
    if ! travel_direct "$root" "$rel"; then
      [[ "$state" == 2 ]] && continue
      echo "❌ Written through a symlink, not deleted: $path" >&2; rc=1
    elif [[ -d "$path" && ! -L "$path" ]]; then
      rmdir -- "$path" || { echo "❌ Could not delete: $path" >&2; rc=1; }
    else
      rm -f -- "$path" || { echo "❌ Could not delete: $path" >&2; rc=1; }
    fi
  done
  if [[ "$2" == 0 && -d "$root" ]]; then
    rmdir -- "$root" || { echo "❌ Could not delete: $root" >&2; rc=1; }
  fi
  return "$rc"
}

# Lee el tar entero antes de extraer: uno roto o vacío no debe tocar el destino.
# Vacío = nada bajo el primer componente, que es lo que descarta --strip-components.
# Si la extracción falla o se interrumpe, lo parcial se borra (travel_discard).
safe_extract() {  # safe_extract <tar.gz> <destino>
  local list root existed=0 retry="The encrypted copy was not touched; you can retry."
  local -a TRAVEL_ENTRIES
  if ! list=$(travel_list "$1") ||! grep -q '/.' <<< "$list"; then
    echo "❌ Extraction failed: damaged or empty archive. $2 was not modified. $retry" >&2; return 1
  fi
  [[ -d "$2" ]] && existed=1
  if ! { mkdir -p "$2" && root=$(cd -P -- "$2" && pwd -P); }; then
    echo "❌ Extraction failed: cannot use $2. $retry" >&2; return 1
  fi
  travel_snapshot "$root" "$list"
  # Una señal a mitad de extracción también deja parcial: mismo borrado.
  trap 'travel_abort "$1" "$2" "$root" "$existed" "$list"; exit 129' HUP
  trap 'travel_abort "$1" "$2" "$root" "$existed" "$list"; exit 130' INT
  trap 'travel_abort "$1" "$2" "$root" "$existed" "$list"; exit 143' TERM
  if tar xzf "$1" -C "$root" --strip-components=1; then trap - HUP INT TERM; return 0; fi
  travel_abort "$1" "$2" "$root" "$existed" "$list"
  trap - HUP INT TERM
  return 1
}

# Deshace una extracción a medias. Usa TRAVEL_ENTRIES de safe_extract.
travel_abort() {  # travel_abort <tar.gz> <destino> <raíz> <ya existía: 0|1> <lista del tar>
  trap '' HUP INT TERM  # una segunda señal no debe cortar el borrado
  if ! travel_discard "$3" "$4"; then
    echo "❌ Extraction failed: some partial files could NOT be deleted (listed above)." >&2
  elif travel_list_exact "$1" "$5"; then
    echo "❌ Extraction failed: files created by this run were deleted." >&2
  else
    echo "❌ Extraction failed: some names in the archive cannot be read back; partial files may remain in $2." >&2
  fi
  if [[ "$4" == 1 ]]; then
    echo "⚠️  $2 may be incomplete: files that already existed may have been overwritten." >&2
  fi
  echo "The encrypted copy was not touched; you can retry." >&2
}

# ── Pack: create portable package ───────────────────────────────────
do_pack() {
  local ts pkg_dir version size
  ts=$(get_timestamp); pkg_dir="$OUTPUT_DIR/savia-portable-$ts"
  if [ -d "$pkg_dir" ]; then
    log_warn "Package dir already exists: $pkg_dir"; return 1
  fi
  log_info "Creating portable package at $pkg_dir ..."
  mkdir -p "$pkg_dir/portable-config" "$pkg_dir/profiles"
  # 1 — Shallow clone
  log_info "Step 1/5 — Shallow clone..."
  git clone --depth 1 "file://$WORKSPACE_DIR" "$pkg_dir/pm-workspace" 2>/dev/null
  log_ok "Repository cloned (depth=1)"
  # 2 — Manifest
  log_info "Step 2/5 — Manifest..."
  version=$(get_version)
  cat > "$pkg_dir/portable-config/manifest.json" <<MANIFEST
{ "tool":"pm-workspace","version":"$version","date":"$(get_date)",
  "os_origin":"$(uname -s)",
  "components":{"pm-workspace":true,"profiles":false,"dependencies_list":true}}
MANIFEST
  log_ok "Manifest created"
  # 3 — Dependencies
  log_info "Step 3/5 — Dependencies list..."
  cat > "$pkg_dir/portable-config/dependencies.txt" <<'DEPS'
git       # Version control (required)
openssl   # Encryption (required)
bash      # Version 4+ (required)
curl      # HTTP client (required)
jq        # JSON processing (required)
node      # Node.js for Claude Code (recommended)
npm       # Claude Code installer (recommended)
DEPS
  log_ok "Dependencies list created"
  # 4 — Encrypted backup
  log_info "Step 4/5 — Encrypted backups..."
  if [ -d "$BACKUP_DIR" ]; then
    local latest; latest=$(ls -t "$BACKUP_DIR"/pm-backup-*.enc 2>/dev/null | head -1)
    if [ -n "$latest" ]; then
      cp "$latest" "$pkg_dir/profiles/"
      sed -i 's/"profiles":false/"profiles":true/' \
        "$pkg_dir/portable-config/manifest.json" 2>/dev/null || true
      log_ok "Backup included: $(basename "$latest")"
    else log_warn "No encrypted backups found"; fi
  else log_warn "No backup directory"; fi
  # 5 — Entry point
  log_info "Step 5/5 — Entry point..."
  cat > "$pkg_dir/savia-init.sh" <<'INITSCRIPT'
#!/bin/bash
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$D/pm-workspace/scripts/savia-travel.sh" ]; then
  bash "$D/pm-workspace/scripts/savia-travel.sh" init "$D"
else echo "ERROR: pm-workspace not found."; exit 1; fi
INITSCRIPT
  chmod +x "$pkg_dir/savia-init.sh"
  log_ok "Entry point created"
  # Summary
  size=$(du -sh "$pkg_dir" 2>/dev/null | cut -f1)
  echo ""
  echo -e "${CYAN}=== Package Summary ===${NC}"
  echo "  Location: $pkg_dir"
  echo "  Size:     $size"
  echo "  Version:  $version"
  echo ""
  echo "Copy to USB or cloud. On new machine: bash savia-init.sh"
}

# ── Init: bootstrap on new machine ─────────────────────────────────
do_init() {
  local pkg_path="${1:-}"
  if [ -z "$pkg_path" ] || [ ! -d "$pkg_path" ]; then
    log_error "Usage: savia-travel.sh init <path-to-savia-portable>"; return 1
  fi
  log_info "Bootstrapping from $pkg_path ..."
  # 1 — Detect OS
  local os_type="unknown"
  case "${OSTYPE:-}" in
    linux*) os_type="Linux" ;; darwin*) os_type="macOS" ;;
    msys*|cygwin*) os_type="WSL" ;;
  esac
  log_info "OS: $os_type"
  # 2 — Check deps
  local missing=()
  for dep in git openssl bash curl jq; do
    command -v "$dep" &>/dev/null || missing+=("$dep")
  done
  [ "${BASH_VERSINFO[0]:-0}" -lt 4 ] && missing+=("bash4+")
  if [ ${#missing[@]} -gt 0 ]; then
    log_error "Missing: ${missing[*]}"
    case "$os_type" in
      Linux) echo "  sudo apt install ${missing[*]}" ;;
      macOS) echo "  brew install ${missing[*]}" ;;
      *)     echo "  Install manually: ${missing[*]}" ;;
    esac
    return 1
  fi
  log_ok "All dependencies found"
  # 3 — Claude Code
  if command -v npm &>/dev/null; then
    if ! command -v claude &>/dev/null; then
      log_info "Installing Claude Code via npm..."
      npm install -g @anthropic-ai/claude-code@2.1.332 2>/dev/null && \
        log_ok "Claude Code installed" || \
        log_warn "Install failed — install Claude Code manually"
    else log_ok "Claude Code already installed"; fi
  else log_warn "npm not found — install Node.js for Claude Code"; fi
  # 4 — Copy workspace
  local target="$HOME/claude"
  if [ -d "$target/.git" ]; then
    log_ok "pm-workspace exists at $target"
  elif [ -d "$pkg_path/pm-workspace" ]; then
    log_info "Copying pm-workspace to $target ..."
    cp -r "$pkg_path/pm-workspace" "$target"
    log_ok "Installed at $target"
  else log_error "No pm-workspace in package"; fi
  # 5 — Restore profile
  local enc_file
  enc_file=$(ls "$pkg_path/profiles/"*.enc 2>/dev/null | head -1 || true)
  if [ -n "$enc_file" ] && [ -f "$target/scripts/backup.sh" ]; then
    log_info "Restoring encrypted profile..."
    bash "$target/scripts/backup.sh" restore "$enc_file" || \
      log_warn "Restore failed — run /backup restore manually"
  else log_info "No profile backup to restore"; fi
  # Summary
  echo ""
  echo -e "${CYAN}=== Bootstrap Complete ===${NC}"
  echo "  OS:           $os_type"
  echo "  pm-workspace: $target"
  echo "  Claude Code:  $(command -v claude &>/dev/null && echo 'yes' || echo 'no')"
  echo ""
  echo "Next: cd $target && claude"
  echo "Then: /profile-setup to configure your identity"
}
