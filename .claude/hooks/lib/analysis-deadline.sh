# analysis-deadline.sh — plazo propio para hooks que bloquean.
#
# El arnés mata a los 5 s (settings.json) y un hook muerto por tiempo NO bloquea: la herramienta
# sigue. Con entradas de varios MB el análisis completo no cabe en ese plazo, así que el hook se
# corta solo a los 4 s y bloquea.
#
# Uso: savia_deadline "${BASH_SOURCE[0]}" NOMBRE   (antes de leer stdin)
#      savia_read_input SEGUNDOS NOMBRE            (deja stdin en INPUT)

# Una lectura cortada o fallida deja INPUT a medias o vacío y parecería «nada que evaluar»: bloquea.
# Sin `timeout` (macOS sin coreutils) se lee con `cat`; no hay plazo propio, aquí ni en savia_deadline.
savia_read_input() {
  INPUT=""
  [[ -t 0 ]] && return 0
  if command -v timeout >/dev/null 2>&1; then
    INPUT=$(timeout "$1" cat 2>/dev/null)
  else
    INPUT=$(cat 2>/dev/null)
  fi
  [[ $? -eq 0 ]] && return 0
  echo "BLOQUEADO [$2]: la entrada no llegó entera; no se puede evaluar." >&2
  exit 2
}

savia_deadline() {
  # Ya dentro del hijo vigilado: seguir con el hook.
  if [[ "${SAVIA_DEADLINE_CHILD:-}" == "$1" ]]; then
    unset SAVIA_DEADLINE_CHILD
    return 0
  fi
  command -v timeout >/dev/null 2>&1 || return 0
  local rc
  SAVIA_DEADLINE_CHILD="$1" timeout -k 0.5 4 bash "$1"
  rc=$?
  if [[ $rc -eq 124 || $rc -eq 137 ]]; then
    echo "BLOQUEADO [$2]: no se pudo analizar la entrada completa en 4 s; no se deja pasar sin mirarla entera. Parte el contenido o el comando en trozos más pequeños." >&2
    exit 2
  fi
  exit "$rc"
}
