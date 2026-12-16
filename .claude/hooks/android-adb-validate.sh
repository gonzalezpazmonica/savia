#!/usr/bin/env bash
set -uo pipefail
# android-adb-validate.sh — PreToolUse hook for ADB command safety
# Classifies ADB commands: safe → risky → blocked
# Hook protocol: exit 0 = allow, exit 2 = block
# Profile tier: standard

# Con el límite de tamaño de fichero (ulimit -f) agotado, SIGXFSZ mataba el proceso con 153 (no 2) y
# el hook fallaba abierto. Se ignora la señal: la escritura devuelve error y _log_or_block bloquea con 2.
trap '' XFSZ

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

# La orden llega por stdin (tool_input.command); TOOL_INPUT no lo define ningún runtime y leerla
# sola dejaba el guard inerte. Se conserva como respaldo.
# stdin es la fuente autorizada; la variable solo vale de respaldo si stdin llega vacío (una variable
# heredada en el entorno no puede sustituir a la entrada real y anular la evaluación).
_raw=""
if [[ ! -t 0 ]]; then _raw=$(timeout 3 cat 2>/dev/null || true); fi
if [[ -n "$_raw" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/hook-input.sh"
  hook_extract_command "$_raw" || exit 2   # JSON malformado → bloqueo (fallo cerrado)
  TOOL_INPUT="$HOOK_COMMAND"
else
  TOOL_INPUT="${TOOL_INPUT:-}"
fi
LOG_DIR="$HOME/.claude/logs"
LOG_FILE="$LOG_DIR/android-adb.log"

# Registro cerrado: si no se puede registrar la operación, se bloquea (fallo cerrado).
_log_or_block() {
  if ! printf '%s\n' "$1" >> "$LOG_FILE" 2>/dev/null; then
    echo "ADB operation blocked: cannot write audit log $LOG_FILE" >&2
    exit 2
  fi
}

mkdir -p "$LOG_DIR" 2>/dev/null || true

# Se compara la orden normalizada: sin comillas ni barras de escape y con espacios (tabuladores
# incluidos) colapsados, para que `"adb" shell 'rm -rf x'`, `a\db shell …` o `adb<TAB>shell …` no
# eludan ni el prefiltro ni los patrones. El prefiltro va DESPUÉS de normalizar.
ADB_CMD=$(tr -d "\"'\\\\" <<<"$TOOL_INPUT" | tr -s '[:space:]' ' ')

# Only process ADB commands
if ! grep -qE '(^|[^[:alnum:]_])adb( |_)' <<<"$ADB_CMD"; then
    exit 0
fi

# ─── Blocked operations (never allow) ──────────────────────────────────────
# rm recursivo con cualquier combinación y posición de opciones (-rf, -fr, -R -f, --recursive, o tras la ruta).
BLOCKED_PATTERNS=(
    "adb.*shell.*\\brm\\b.*\\s(-[a-zA-Z]*[rR][a-zA-Z]*|--recursive)\\b"
    "adb.*shell format"
    "adb.*shell dd if="
    "adb.*shell su "
    "adb.*root"
)

for pattern in "${BLOCKED_PATTERNS[@]}"; do
    if grep -qP "$pattern" <<<"$ADB_CMD"; then
        echo "BLOCKED: Destructive ADB operation: $ADB_CMD" >> "$LOG_FILE" 2>/dev/null || true 2>/dev/null || true
        echo "ADB operation blocked for safety: $pattern" >&2
        exit 2
    fi
done

# ─── Risky operations (allow + log) ────────────────────────────────────────
RISKY_PATTERNS=(
    "adb.*install "
    "adb.*uninstall "
    "adb.*shell pm clear"
    "adb.*push "
    "adb.*shell am force-stop"
    "adb.*shell monkey"
    "adb.*reboot"
    "adb_install"
    "adb_uninstall"
    "adb_clear_data"
)

for pattern in "${RISKY_PATTERNS[@]}"; do
    if grep -qP "$pattern" <<<"$ADB_CMD"; then
        _log_or_block "$(date -Iseconds) | RISKY | $ADB_CMD"
        exit 0
    fi
done

# ─── Safe operations (allow silently) ──────────────────────────────────────
_log_or_block "$(date -Iseconds) | SAFE | $ADB_CMD"
exit 0
