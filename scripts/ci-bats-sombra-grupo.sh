#!/usr/bin/env bash
# ci-bats-sombra-grupo.sh — ejecuta un grupo del piloto en sombra de «BATS Hook Tests».
#
# Uso: ci-bats-sombra-grupo.sh <indice> <num_grupos> <seleccion>
#   <seleccion> es la salida de ci-select-bats.sh: "FULL" o nombres de suites de tests/bats/ separados por espacios.
#
# Reparto: la suite en la posición i (lista ordenada, igual que la recorre el job original) va al grupo i % N.
# Semántica de fallo, idéntica al job original:
#   - dinámico: `bats tests/bats/<suite>` en orden y para en la primera roja (paso «Run selected BATS tests»).
#   - FULL: mismas suites que tests/run-all.sh (find tests -name '*.bats' | sort), sigue hasta el final y falla
#     si alguna falló.
# Cada suite deja una línea «SOMBRA-SUITE <ruta>» en el log para que el comparador sepa qué se ejecutó.
set -uo pipefail

idx="${1:?uso: ci-bats-sombra-grupo.sh <indice> <num_grupos> <seleccion>}"
n="${2:?falta num_grupos}"
sel="${3-}"

[[ "$idx" =~ ^[0-9]+$ && "$n" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: indice y num_grupos deben ser enteros" >&2; exit 2; }
(( idx < n )) || { echo "ERROR: indice $idx fuera de rango (< $n)" >&2; exit 2; }
[[ -n "${sel// /}" ]] || { echo "ERROR: selección vacía; el job original tampoco ejecutaría nada" >&2; exit 2; }

root="$(git rev-parse --show-toplevel)"
cd "$root" || exit 2

mine() {  # filtra la lista ordenada y se queda con las posiciones de este grupo
  awk -v i="$idx" -v n="$n" '(NR-1) % n == i'
}

if [[ "$sel" == "FULL" ]]; then
  mapfile -t suites < <(find "$root/tests" -name "*.bats" -type f | sort | mine)
  echo "Grupo $idx/$n (FULL): ${#suites[@]} suites"
  fail=0; failed=""
  for f in "${suites[@]}"; do
    echo "SOMBRA-SUITE ${f#"$root"/}"
    if bats "$f"; then :; else fail=$((fail + 1)); failed+="  FAIL ${f#"$root"/}"$'\n'; fi
  done
  if (( fail > 0 )); then printf 'Suites rojas en el grupo %s:\n%s' "$idx" "$failed"; exit 1; fi
  exit 0
fi

# Dinámico: conserva el orden en que el bucle original recorre la selección.
mapfile -t suites < <(tr ' ' '\n' <<<"$sel" | grep -v '^$' | mine)
echo "Grupo $idx/$n (dinámico): ${#suites[@]} suites"
for t in "${suites[@]}"; do
  [[ "$t" =~ ^[A-Za-z0-9._/-]+\.bats$ && "$t" != *..* ]] || { echo "ERROR: nombre de suite no válido: $t" >&2; exit 2; }
  echo "SOMBRA-SUITE tests/bats/$t"
  bats "tests/bats/$t" || { echo "FAIL: $t"; exit 1; }
done
exit 0
