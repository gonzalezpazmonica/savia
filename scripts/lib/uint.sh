#!/usr/bin/env bash
# scripts/lib/uint.sh — validación única de enteros no negativos (lección L1).
#
# Se valida ANTES de cualquier contexto aritmético: $(( )), (( )) y [[ -gt ]]
# evalúan subíndices, así que "HOME[$(cmd)]" ejecutaría cmd. Bash además lee
# "010" como octal y envuelve en 64 bits sin aviso (2^64-4 * 25 da 200), así que
# la regex exige decimal sin ceros a la izquierda y como mucho 6 cifras; solo
# entonces se compara con el tope, ya sin desbordar.
#
# Uso (con source, ruta relativa al directorio del consumidor):
#   require_uint NAME VALUE [MAX] [RC]   MAX por defecto UINT_MAX (999999)
#                                        RC  por defecto UINT_FAIL_RC (2)
#   _require_uint NAME VALUE [MAX]       firma histórica de court-review.sh y
#                                        coherence-court.sh; usa UINT_FAIL_RC.
# Un rechazo escribe "ERROR: ..." en stderr y sale (exit) con RC.

# Asignación incondicional: el entorno no puede subir el tope ni poner RC=0.
UINT_MAX=999999
UINT_FAIL_RC=2

_UINT_RE='^(0|[1-9][0-9]{0,5})$'

require_uint() {
  local name="$1" value="$2" max="${3:-$UINT_MAX}" rc="${4:-$UINT_FAIL_RC}"
  [[ "$rc" =~ ^[1-9][0-9]?$ ]] || rc=2
  if ! [[ "$max" =~ ^(0|[1-9][0-9]{0,17})$ ]]; then
    echo "ERROR: $name has an invalid maximum: '$max'" >&2
    exit "$rc"
  fi
  if ! [[ "$value" =~ $_UINT_RE ]]; then
    echo "ERROR: $name must be an integer 0-$max without leading zeros: '$value'" >&2
    exit "$rc"
  fi
  if [[ "$value" -gt "$max" ]]; then
    echo "ERROR: $name out of range 0-$max: '$value'" >&2
    exit "$rc"
  fi
}

_require_uint() { require_uint "$1" "$2" "${3:-}"; }
