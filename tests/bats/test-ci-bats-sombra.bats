#!/usr/bin/env bats
# Piloto en sombra de «BATS Hook Tests»: repartidor de grupos (ci-bats-sombra-grupo.sh), comparador de flujos
# (ci-bats-sombra-compare.py) y aislamiento del workflow (bats-sombra.yml no toca checks obligatorios).
# Ref: .github/workflows/ci.yml, job bats-tests («BATS Hook Tests»), que el piloto replica sin sustituir.

ROOT="$BATS_TEST_DIRNAME/../.."
SCRIPT="scripts/ci-bats-sombra-grupo.sh"
GRUPO="$ROOT/$SCRIPT"
CMP="$ROOT/scripts/ci-bats-sombra-compare.py"
WF="$ROOT/.github/workflows/bats-sombra.yml"
FIX="$ROOT/tests/fixtures/bats-sombra"

setup() {
  TMP="$(mktemp -d)"
  REPO="$TMP/repo"
  mkdir -p "$REPO/tests/bats" "$REPO/tests/otra" "$REPO/scripts"
  cp "$GRUPO" "$REPO/scripts/"
  for s in a b c d e; do
    printf '#!/usr/bin/env bats\n@test "%s pasa" { true; }\n' "$s" > "$REPO/tests/bats/test-$s.bats"
  done
  printf '#!/usr/bin/env bats\n@test "roja" { false; }\n' > "$REPO/tests/bats/test-roja.bats"
  printf '#!/usr/bin/env bats\n@test "fuera de bats" { true; }\n' > "$REPO/tests/otra/test-z.bats"
  git -C "$REPO" init -q
}

teardown() {
  rm -rf "$TMP"
}

grupo() { (cd "$REPO" && bash scripts/ci-bats-sombra-grupo.sh "$@"); }

@test "dinámico: cada suite cae en exactamente un grupo y la unión es la selección" {
  sel="test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats"
  todas=""
  for i in 0 1 2 3; do
    run grupo "$i" 4 "$sel"
    [ "$status" -eq 0 ]
    todas+="$(grep '^SOMBRA-SUITE' <<<"$output" | sed 's/^SOMBRA-SUITE tests\/bats\///') "
  done
  [ "$(tr ' ' '\n' <<<"$todas" | grep -v '^$' | sort | tr '\n' ' ')" = "test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats " ]
  [ "$(tr ' ' '\n' <<<"$todas" | grep -v '^$' | sort | uniq -d | wc -l)" -eq 0 ]
}

@test "dinámico: el reparto es por posición (i módulo N, función mine)" {
  run grupo 1 4 "test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SOMBRA-SUITE tests/bats/test-b.bats"* ]]
  [[ "$output" != *"test-a.bats"* ]]
  [[ "$output" != *"test-e.bats"* ]]
}

@test "fail-fast dinámico: para en la primera suite roja, como el paso original" {
  run grupo 0 1 "test-a.bats test-roja.bats test-b.bats"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL: test-roja.bats"* ]]
  [[ "$output" != *"SOMBRA-SUITE tests/bats/test-b.bats"* ]]
}

@test "FULL: recorre todas las suites de tests/ como run-all.sh y falla al final" {
  run grupo 0 1 FULL
  [ "$status" -eq 1 ]
  [[ "$output" == *"SOMBRA-SUITE tests/otra/test-z.bats"* ]]
  [[ "$output" == *"SOMBRA-SUITE tests/bats/test-e.bats"* ]]
  [[ "$output" == *"FAIL tests/bats/test-roja.bats"* ]]
  [ "$(grep -c '^SOMBRA-SUITE' <<<"$output")" -eq 7 ]
}

@test "FULL: un grupo sin suites rojas termina en verde" {
  # Orden: bats/test-a..e, bats/test-roja, otra/test-z → grupo 0 de 2 = a, c, e, z.
  run grupo 0 2 FULL
  [ "$status" -eq 0 ]
  [ "$(grep -c '^SOMBRA-SUITE' <<<"$output")" -eq 4 ]
  [[ "$output" == *"SOMBRA-SUITE tests/otra/test-z.bats"* ]]
  [[ "$output" != *"test-roja"* ]]
}

@test "invalid/boundary: rechaza índice fuera de rango, enteros no válidos y selección empty" {
  run grupo 4 4 "test-a.bats"
  [ "$status" -eq 2 ]
  run grupo x 4 "test-a.bats"
  [ "$status" -eq 2 ]
  run grupo 0 4 "   "
  [ "$status" -eq 2 ]
}

@test "invalid: rechaza (reject) nombres de suite con recorrido de ruta o metacaracteres" {
  run grupo 0 1 "../../etc/passwd.bats"
  [ "$status" -eq 2 ]
  run grupo 0 1 'test-a.bats;touch'
  [ "$status" -eq 2 ]
}

@test "comparador: mismo SHA, mismas pruebas y mismo veredicto → rc 0" {
  run python3 "$CMP" abc1234 --fixture "$FIX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**Veredicto coincide:** sí"* ]]
  [[ "$output" == *"**Mismo conjunto de pruebas y resultados:** sí"* ]]
  [[ "$output" == *"| tiempo de pared (min) | 20.0 |"* ]]
  [[ "$output" == *"| minutos de runner (redondeo por job) | 20 | 15 |"* ]]
}

@test "comparador: una prueba que solo corre en un flujo sale como diferencia y rc 1" {
  cp -r "$FIX" "$TMP/fx"
  printf '%s\n' 'ok 9 prueba extra' >> "$TMP/fx/log-22.txt"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 1 ]
  [[ "$output" == *"### Solo en la sombra (1)"* ]]
  [[ "$output" == *"bats: prueba extra → ok"* ]]
}

@test "comparador: veredictos distintos → «NO» y rc 1" {
  cp -r "$FIX" "$TMP/fx"
  sed -i 's/"id":22,"name":"BATS sombra \/ b1","status":"completed","conclusion":"success"/"id":22,"name":"BATS sombra \/ b1","status":"completed","conclusion":"failure"/' "$TMP/fx/jobs-2.json"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 1 ]
  [[ "$output" == *"| veredicto | éxito | fallo |"* ]]
  [[ "$output" == *"**Veredicto coincide:** NO"* ]]
}

@test "missing: sin log o con job en curso → NO VERIFICADO, nunca zero" {
  cp -r "$FIX" "$TMP/fx"
  rm "$TMP/fx/log-21.txt"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: falta el log"* ]]
  sed -i 's/"id":10,"name":"BATS Hook Tests","status":"completed","conclusion":"success","started_at":"2026-12-03T07:00:00Z","completed_at":"2026-12-03T07:20:00Z"/"id":10,"name":"BATS Hook Tests","status":"in_progress","conclusion":null,"started_at":"2026-12-03T07:00:00Z","completed_at":null/' "$TMP/fx/jobs-1.json"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | NO VERIFICADO (en curso) | éxito |"* ]]
  [[ "$output" == *"**Veredicto coincide:** NO VERIFICADO (actual: NO VERIFICADO (en curso); sombra: éxito)"* ]]
  [[ "$output" == *"| tiempo de pared (min) | NO VERIFICADO |"* ]]
}

@test "veredicto: cancelación y fallo por timeout se distinguen; cancelación no es comparable" {
  cp -r "$FIX" "$TMP/fx"
  sed -i 's/"id":22,"name":"BATS sombra \/ b1","status":"completed","conclusion":"success"/"id":22,"name":"BATS sombra \/ b1","status":"completed","conclusion":"cancelled"/' "$TMP/fx/jobs-2.json"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | éxito | cancelación |"* ]]
  [[ "$output" == *"NO VERIFICADO (actual: éxito; sombra: cancelación)"* ]]
  sed -i 's/"conclusion":"cancelled"/"conclusion":"timed_out"/' "$TMP/fx/jobs-2.json"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 1 ]
  [[ "$output" == *"| veredicto | éxito | fallo |"* ]]
}

@test "missing: flujo sin job → ausente, no comparable" {
  cp -r "$FIX" "$TMP/fx"
  printf '{"jobs":[]}\n' > "$TMP/fx/jobs-2.json"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx"
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | éxito | ausente |"* ]]
  [[ "$output" == *"NO VERIFICADO (actual: éxito; sombra: ausente)"* ]]
}

@test "nonexistent/invalid: ignora runs de otro SHA y rechaza un SHA mal formado" {
  run python3 "$CMP" fff0000 --fixture "$FIX"
  [ "$status" -eq 3 ]
  [[ "$output" == *"run/3"* ]]
  [[ "$output" == *"Run sombra (bats-sombra.yml): NO VERIFICADO"* ]]
  run python3 "$CMP" 'abc;rm' --fixture "$FIX"
  [ "$status" -eq 2 ]
}

@test "workflow en sombra: sin merge_group, sin permisos de escritura y sin el nombre del check obligatorio" {
  run grep -E '^\s+merge_group:' "$WF"
  [ "$status" -eq 1 ]
  run grep -E 'write' "$WF"
  [ "$status" -eq 1 ]
  run grep -E 'name: BATS Hook Tests$' "$WF"
  [ "$status" -eq 1 ]
  grep -qE '^  contents: read$' "$WF"
}

@test "los guiones del piloto son estrictos (set -uo pipefail)" {
  grep -qE '^set -uo pipefail$' "$GRUPO"
  head -1 "$GRUPO" | grep -q '^#!/usr/bin/env bash$'
}

@test "workflow en sombra: copia la selección de ci.yml (umbral y base)" {
  grep -q 'SAVIA_BATS_FULL_THRESHOLD_PCT: 50' "$ROOT/.github/workflows/ci.yml"
  grep -q 'SAVIA_BATS_FULL_THRESHOLD_PCT: 50' "$WF"
  grep -q 'bash scripts/ci-select-bats.sh --base "$SELECT_BASE"' "$WF"
  grep -q 'grupo: \[fijos, post, b0, b1, b2, b3\]' "$WF"
}
