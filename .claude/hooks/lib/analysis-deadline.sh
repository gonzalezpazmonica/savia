# shellcheck shell=bash
# analysis-deadline.sh — plazo propio para hooks que bloquean.
#
# El arnés mata a los 5 s (settings.json) y un hook muerto por tiempo NO bloquea: la herramienta
# sigue. Con entradas de varios MB el análisis completo no cabe en ese plazo, así que el hook se
# corta solo a los 4 s y bloquea.
#
# Uso: savia_deadline "${BASH_SOURCE[0]}" NOMBRE   (antes de leer stdin)
#      savia_read_input SEGUNDOS NOMBRE            (deja stdin en INPUT)

# Una lectura cortada o fallida deja INPUT a medias o vacío y parecería «nada que evaluar»: bloquea.
# Sin un `timeout` que responda (macOS sin coreutils) se lee con `cat` y manda el plazo de
# savia_deadline; SEGUNDOS no se aplica.
# `command`: sin un timeout de confianza, safe-env.sh define una función `timeout` que no corta.
savia_read_input() {
  INPUT=""
  [[ -t 0 ]] && return 0
  if command timeout --version >/dev/null 2>&1; then
    INPUT=$(command timeout "$1" cat 2>/dev/null)
  else
    INPUT=$(cat 2>/dev/null)
  fi
  [[ $? -eq 0 ]] && return 0
  echo "BLOQUEADO [$2]: la entrada no llegó entera; no se puede evaluar." >&2
  exit 2
}

# Marca del hijo vigilado: va por argumento, que solo pone este fichero, y no por el entorno, que
# arrastra cualquier valor de la sesión. `source` sin argumentos conserva los del hook.
_SAVIA_DEADLINE_ARG="${1:-}"

savia_deadline() {
  # Ya dentro del hijo vigilado: seguir con el hook.
  [[ "$_SAVIA_DEADLINE_ARG" == "--savia-deadline-child" ]] && return 0
  local rc w
  # `command`: sin un timeout de confianza, safe-env.sh define una función `timeout` que no corta.
  if command timeout --version >/dev/null 2>&1; then
    w=(command timeout -k 0.5 4)
  elif command -v python3 >/dev/null 2>&1; then
    w=(python3 -I -c 'import os, signal, subprocess, sys
p = subprocess.Popen(sys.argv[2:], start_new_session=True)
try:
    rc = p.wait(timeout=float(sys.argv[1]))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    sys.exit(124)
sys.exit(rc if rc >= 0 else 128 - rc)' 4)
  else
    echo "BLOQUEADO [$2]: sin timeout ni python3 no hay plazo propio; no se puede evaluar." >&2
    exit 2
  fi
  "${w[@]}" "${BASH:-bash}" "$1" --savia-deadline-child
  rc=$?
  [[ $rc -eq 0 || $rc -eq 2 ]] && exit "$rc"
  if [[ $rc -eq 124 || $rc -eq 137 ]]; then
    echo "BLOQUEADO [$2]: no se pudo analizar la entrada completa en 4 s; no se deja pasar sin mirarla entera. Parte el contenido o el comando en trozos más pequeños." >&2
  else
    echo "BLOQUEADO [$2]: el análisis terminó con error ($rc); no se puede evaluar." >&2
  fi
  exit 2
}
