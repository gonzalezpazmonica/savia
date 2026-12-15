#!/usr/bin/env bash
# always-on-install-cron.sh — Install scheduled monitoring detectors (SE-279 S3)
#
# Installs crontab entries for always-on detectors.
# Supports --dry-run, --remove, --list modes.
# Alternative: systemd timer (Linux) or launchd (macOS).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DETECTORS_DIR="${SCRIPT_DIR}/always-on/detectors"
RUNNER="${SCRIPT_DIR}/always-on-runner.sh"
CRONTAB_TEMPLATE="${SCRIPT_DIR}/always-on/crontab.template"
CRONTAB_MARKER="# >>> SE-279 always-on detectors >>>"
CRONTAB_END_MARKER="# <<< SE-279 always-on detectors <<<"

MODE="install"

usage() {
  cat <<USG
Usage: always-on-install-cron.sh [--dry-run] [--remove] [--list]

Modes:
  (default)  Install crontab entries for always-on detectors
  --dry-run   Show what would be installed
  --remove    Remove SE-279 crontab entries
  --list      List currently installed SE-279 entries
USG
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --remove) MODE="remove"; shift ;;
    --list) MODE="list"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown arg: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# --- Detector schedule definitions ---
# Format: cron_expression detector_id description
declare -a SCHEDULES=(
  "0 9-18/4 * * 1-5|sprint-blocker-watch|Check blocked PBIs > 48h (every 4h, work hours)"
  "0 */6 * * *|pr-stale-watch|Check stale PRs > 24h (every 6h)"
  "0 7 * * *|drift-daily|Daily drift check (07:00)"
  "0 9 * * 1|dependency-cve-watch|Weekly CVE scan (Monday 09:00)"
  "0 2 * * *|memory-consolidation|Daily memory consolidation check (02:00)"
)

# Cita un dato para el shell POSIX de cron: comillas simples; % es especial en cron.
shq() {
  local s="$1" q="'"
  s="${s//$q/$q\\$q$q}"
  s="${q}${s}${q}"
  printf '%s' "${s//%/\\%}"
}

generate_entries() {
  echo "$CRONTAB_MARKER"
  echo "# Installed by scripts/always-on-install-cron.sh (SE-279)"
  echo "# $(date)"
  echo "#"

  for entry in "${SCHEDULES[@]}"; do
    IFS='|' read -r cron_expr detector_id description <<< "$entry"
    DETECTOR_SCRIPT="${DETECTORS_DIR}/${detector_id}.sh"

    if [[ -f "$DETECTOR_SCRIPT" ]]; then
      echo "$cron_expr cd $(shq "$SCRIPT_DIR/..") && bash $(shq "$RUNNER") $detector_id >> output/always-on/cron.log 2>&1 # $description"
    else
      echo "# $cron_expr (SKIPPED: detector $detector_id not found) # $description"
    fi
  done

  echo "$CRONTAB_END_MARKER"
}

# Lee el crontab en CURRENT. "Sin crontab" es vacío; cualquier otro fallo aborta.
read_crontab() {
  local err rc
  err=$(mktemp) || { echo "ERROR: no se pudo crear un temporal" >&2; exit 1; }
  CURRENT=$(crontab -l 2>"$err"); rc=$?
  if [[ $rc -ne 0 ]]; then
    if [[ $rc -eq 1 ]] && grep -qi "no crontab" "$err"; then
      CURRENT=""
    else
      echo "ERROR: no se pudo leer el crontab (rc=$rc): $(cat "$err")" >&2
      rm -- "$err"
      exit 1
    fi
  fi
  rm -- "$err"
}

# Exige 0 marcadores o un único par inicio->fin en orden; si no, aborta sin escribir.
# Deja BLOCK_PRESENT=1/0.
check_block() {
  local nb ne lb le
  nb=$(printf '%s\n' "$CURRENT" | grep -cxF -- "$CRONTAB_MARKER")
  ne=$(printf '%s\n' "$CURRENT" | grep -cxF -- "$CRONTAB_END_MARKER")
  BLOCK_PRESENT=0
  if [[ $nb -eq 0 && $ne -eq 0 ]]; then
    return 0
  fi
  if [[ $nb -eq 1 && $ne -eq 1 ]]; then
    lb=$(printf '%s\n' "$CURRENT" | grep -nxF -- "$CRONTAB_MARKER" | cut -d: -f1)
    le=$(printf '%s\n' "$CURRENT" | grep -nxF -- "$CRONTAB_END_MARKER" | cut -d: -f1)
    if [[ $lb -lt $le ]]; then
      BLOCK_PRESENT=1
      return 0
    fi
  fi
  echo "ERROR: bloque SE-279 incompleto o duplicado en el crontab (inicio=$nb, fin=$ne); no se modifica nada. Corrígelo a mano." >&2
  exit 1
}

strip_block() {
  printf '%s\n' "$CURRENT" | awk -v b="$CRONTAB_MARKER" -v e="$CRONTAB_END_MARKER" '
    $0 == b { skip = 1; next }
    $0 == e { skip = 0; next }
    !skip { print }'
}

write_crontab() {
  if ! printf '%s\n' "$1" | crontab -; then
    echo "ERROR: crontab no aceptó la escritura; no se ha modificado nada." >&2
    exit 1
  fi
}

case "$MODE" in
  list)
    echo "==> SE-279 crontab entries"
    read_crontab
    check_block
    if [[ $BLOCK_PRESENT -eq 1 ]]; then
      printf '%s\n' "$CURRENT" | awk -v b="$CRONTAB_MARKER" -v e="$CRONTAB_END_MARKER" '
        $0 == b { p = 1 } p { print } $0 == e { p = 0 }'
    else
      echo "  No SE-279 entries found."
    fi
    ;;

  dry-run)
    echo "==> Would install these crontab entries:"
    echo ""
    generate_entries
    ;;

  remove)
    echo "==> Removing SE-279 crontab entries..."
    read_crontab
    check_block
    if [[ $BLOCK_PRESENT -eq 1 ]]; then
      write_crontab "$(strip_block)"
      echo "  Removed."
    else
      echo "  No SE-279 entries found."
    fi
    ;;

  install)
    echo "==> Installing SE-279 crontab entries..."

    # Check runner exists
    if [[ ! -f "$RUNNER" ]]; then
      echo "ERROR: always-on-runner.sh not found at $RUNNER" >&2
      exit 1
    fi

    # Remove existing entries first (idempotent)
    read_crontab
    check_block
    if [[ $BLOCK_PRESENT -eq 1 ]]; then
      CURRENT=$(strip_block)
    fi

    # Append new entries
    NEW_ENTRIES=$(generate_entries)
    write_crontab "$(printf '%s\n\n%s' "$CURRENT" "$NEW_ENTRIES")"

    echo "  Installed $(echo "$NEW_ENTRIES" | grep -c '^[0-9*]') detectors."
    echo "  Logs: output/always-on/cron.log"
    echo ""
    echo "  Verify with: crontab -l | grep SE-279"
    ;;
esac
