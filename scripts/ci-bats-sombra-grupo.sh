#!/usr/bin/env bash
# ci-bats-sombra-grupo.sh — reparto y ejecución de un grupo del piloto en sombra de «BATS Hook Tests».
#
# Uso:
#   ci-bats-sombra-grupo.sh <indice> <num_grupos> <seleccion>    ejecuta el grupo <indice>
#   ci-bats-sombra-grupo.sh --plan <num_grupos> <seleccion>      solo imprime el reparto de todos los grupos
#   <seleccion> es la salida de ci-select-bats.sh: "FULL" o nombres de suites de tests/bats/ separados por espacios.
#
# Reparto (función mine): la suite en la posición i de la lista ordenada va al grupo i % N. El plan y los grupos
# usan la misma función, así que el comparador puede exigir que cada grupo ejecute exactamente lo que el plan le
# asignó, y aceptar un grupo vacío solo si el plan dice que no tenía suites.
# Semántica de fallo, idéntica al job original:
#   - dinámico: `bats tests/bats/<suite>` en orden y para en la primera roja (paso «Run selected BATS tests»).
#   - FULL: mismas suites que tests/run-all.sh (find tests -name '*.bats' | sort), sigue hasta el final y falla
#     si alguna falló.
# Marcas en el log: «SOMBRA-MODO», «SOMBRA-PLAN <g> <ruta>», «SOMBRA-PLAN-TOTAL <g> <n>» y «SOMBRA-SUITE <ruta>».
set -uo pipefail

plan=0
if [[ "${1-}" == "--plan" ]]; then plan=1; shift; set -- 0 "$@"; fi
idx="${1:?uso: ci-bats-sombra-grupo.sh <indice> <num_grupos> <seleccion> | --plan <num_grupos> <seleccion>}"
n="${2:?falta num_grupos}"
sel="${3-}"

[[ "$idx" =~ ^[0-9]+$ ]] || { echo "ERROR: indice y num_grupos deben ser enteros" >&2; exit 2; }
[[ "$n" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: indice y num_grupos deben ser enteros" >&2; exit 2; }
(( idx < n )) || { echo "ERROR: indice $idx fuera de rango (< $n)" >&2; exit 2; }
[[ -n "${sel// /}" ]] || { echo "ERROR: selección vacía; el job original tampoco ejecutaría nada" >&2; exit 2; }

root="$(git rev-parse --show-toplevel)"
cd "$root" || exit 2

lista() {  # lista ordenada de rutas relativas, en el orden en que la recorre el job original
  if [[ "$sel" == "FULL" ]]; then
    # El cwd es la raíz: rutas ya relativas, sin meter la ruta del repo en ningún programa.
    find tests -name "*.bats" -type f ! -name "test-browser-daemon-chromium.bats" | sort
  else
    local t
    for t in $sel; do
      [[ "$t" =~ ^[A-Za-z0-9._/-]+\.bats$ && "$t" != *..* ]] || { echo "ERROR: nombre de suite no válido: $t" >&2; return 2; }
      echo "tests/bats/$t"
    done
  fi
}

mine() {  # posiciones de un grupo
  awk -v i="$1" -v n="$n" '(NR-1) % n == i'
}

todas="$(lista)" || exit 2
modo=$([[ "$sel" == "FULL" ]] && echo FULL || echo dinamico)

if (( plan )); then
  echo "SOMBRA-MODO $modo"
  for ((g = 0; g < n; g++)); do
    asignadas="$(grep -v '^$' <<<"$todas" | mine "$g")"
    while IFS= read -r s; do [[ -n "$s" ]] && echo "SOMBRA-PLAN b$g $s"; done <<<"$asignadas"
    echo "SOMBRA-PLAN-TOTAL b$g $(grep -c . <<<"$asignadas")"
  done
  exit 0
fi

mapfile -t suites < <(grep -v '^$' <<<"$todas" | mine "$idx")
echo "SOMBRA-MODO $modo"
echo "Grupo $idx/$n ($modo): ${#suites[@]} suites"

if [[ "$modo" == "FULL" ]]; then
  fail=0; failed=""
  for f in "${suites[@]}"; do
    echo "SOMBRA-SUITE $f"
    if bats "$root/$f"; then :; else fail=$((fail + 1)); failed+="  FAIL $f"$'\n'; fi
  done
  if (( fail > 0 )); then printf 'Suites rojas en el grupo %s:\n%s' "$idx" "$failed"; exit 1; fi
  exit 0
fi

for f in "${suites[@]}"; do
  echo "SOMBRA-SUITE $f"
  bats "$f" || { echo "FAIL: ${f#tests/bats/}"; exit 1; }
done
exit 0
