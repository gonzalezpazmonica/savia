#!/usr/bin/env bats
# Revisión independiente r1 de las specs SE-550..SE-555 (HOLD: 2 P1, 6 P2).
# Cada test fija una corrección pedida por la revisora; fallan sobre el SHA 5dfb2a73.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  P="$REPO_ROOT/docs/propuestas"
  S550="$P/SE-550-bats-hook-tests-en-grupos-paralelos.md"
  S551="$P/SE-551-selector-de-suites-e-inventario-de-suites-fuera-de-la-ci-de-pr.md"
  S552="$P/SE-552-recibos-de-merge-sprint-fieles-al-veredicto-independiente.md"
}

# --- P1-1 SE-550: merge_group ---

@test "P1-1: T1 de SE-550 incluye el disparador merge_group" {
  run bash -c "sed -n '/^### Transición/,/^### Reversión/p' '$S550' | grep -c 'merge_group'"
  [ "$output" -ge 1 ]
}

@test "P1-1: SE-550 ya no deja merge_group fuera de alcance" {
  run grep -F 'Tocar `merge_group` o la cola de fusión' "$S550"
  [ "$status" -ne 0 ]
}

@test "P1-1: SE-550 tiene un AC negativo sobre commit de grupo de la cola" {
  run bash -c "sed -n '/^Casos negativos/,/^## Slice/p' '$S550' | grep -ci 'commit de grupo'"
  [ "$output" -ge 1 ]
}

# --- P1-2 SE-552: SHA revisado vs fusionado ---

@test "P1-2: SE-552 lista el campo digest del MERGED" {
  run bash -c "sed -n '/^## Problema/,/^## Lo que he entendido/p' '$S552' | grep -c 'digest'"
  [ "$output" -ge 1 ]
}

@test "P1-2: SE-552 define el SHA revisado desde el manifiesto ligado por digest" {
  run bash -c "sed -n '/^### V\\./,/^### Propuestas/p' '$S552' | grep -i 'manifiesto' | grep -c 'digest'"
  [ "$output" -ge 1 ]
}

@test "P1-2: SE-552 declara NO VERIFICADO cuando falta el manifiesto" {
  run bash -c "grep -i 'manifiesto' '$S552' | grep -c 'NO VERIFICADO'"
  [ "$output" -ge 1 ]
}

@test "P1-2: la escena 4 de SE-552 no afirma que el recibo conserva los dos SHA" {
  run grep -F 'El recibo conserva los dos SHA' "$S552"
  [ "$status" -ne 0 ]
}

# --- P2-1 SE-552: límite de V1 junto a V1 ---

@test "P2-1: el límite de V1 está junto a V1" {
  run bash -c "grep -A2 '^- \\*\\*V1\\.' '$S552' | grep -ci 'misma carpeta\\|mismo directorio'"
  [ "$output" -ge 1 ]
}

# --- P2-2 SE-552: tipos de pr ---

@test "P2-2: SE-552 fija el tipo de pr entre registro y ledger" {
  run bash -c "grep -i 'pr' '$S552' | grep -i 'entero' | grep -ci 'cadena'"
  [ "$output" -ge 1 ]
}

# --- P2-3 y P2-4 SE-551 ---

@test "P2-3: SE-551 no dice que alguien regenera .deps.json" {
  run grep -F 'hasta que alguien regenere' "$S551"
  [ "$status" -ne 0 ]
}

@test "P2-3: SE-551 cita el generador de la CI" {
  run grep -F 'ci-bats-deps.sh --generate' "$S551"
  [ "$status" -eq 0 ]
}

@test "P2-4: SE-551 usa el recuento medido de 150 ficheros" {
  run grep -F '(156 ficheros)' "$S551"
  [ "$status" -ne 0 ]
  run grep -F '(150 ficheros)' "$S551"
  [ "$status" -eq 0 ]
}

@test "P2-4: SE-551 invoca el inventario con python3" {
  run grep -F 'bash scripts/suites-inventory.py' "$S551"
  [ "$status" -ne 0 ]
  run grep -F 'python3 scripts/suites-inventory.py --check' "$S551"
  [ "$status" -eq 0 ]
}

# --- P2-5 SE-550 ---

@test "P2-5: SE-550 no llama suites a las pruebas" {
  run grep -F '1500 suites' "$S550"
  [ "$status" -ne 0 ]
}

@test "P2-5: SE-550 cuenta 4 mediciones equivalentes" {
  run grep -F 'equivalencia en 3 mediciones' "$S550"
  [ "$status" -ne 0 ]
  run grep -F 'equivalencia en 4 mediciones' "$S550"
  [ "$status" -eq 0 ]
}

@test "P2-5: SE-550 declara el coste como cota inferior" {
  run bash -c "grep -i 'cota inferior' '$S550' | wc -l"
  [ "$output" -ge 1 ]
}

# --- P2-6 etiqueta de encargo interno ---

@test "P2-6: ninguna spec SE-550..555 lleva la etiqueta del encargo interno" {
  run bash -c "grep -l 'encargo integra-' '$P'/SE-55[0-5]-*.md"
  [ "$status" -ne 0 ]
}
