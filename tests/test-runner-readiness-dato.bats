#!/usr/bin/env bats
# Un dato nunca forma parte del texto de un programa (lecciones L2 y L5) en
# scripts/always-on-runner.sh y scripts/implementation-readiness.sh.
# Entradas hostiles: id de detector, ruta de informe y texto de la spec con
# comillas dobles y simples, barra invertida, ''' y $(…). Se exige: ningún
# centinela, JSON válido, valores intactos y status/banda sin cambiar.

RUNNER="scripts/always-on-runner.sh"
READINESS="scripts/implementation-readiness.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  TMP="$(mktemp -d "${BATS_TMPDIR:-/tmp}/dato-XXXXXX")"
  export TMP
}

teardown() {
  [[ -n "${TMP:-}" && -d "$TMP" ]] && rm -rf -- "$TMP"
}

# Copia del runner con un detector propio; $1 = id, $2 = JSON que emite.
make_runner() {
  local id="$1" out="$2"
  mkdir -p "$TMP/s/scripts/always-on/detectors"
  cp "$REPO/$RUNNER" "$TMP/s/scripts/always-on-runner.sh"
  printf '#!/usr/bin/env bash\nprintf %%s %q\n' "$out" \
    > "$TMP/s/scripts/always-on/detectors/$id.sh"
}

run_runner() {
  local root="$1"; shift
  ( cd "$TMP" && PROJECT_ROOT="$root" bash "$TMP/s/scripts/always-on-runner.sh" "$@" )
}

assert_no_sentinel() {
  [[ ! -e "$TMP/centinela" ]]
  [[ ! -e "$REPO/centinela" ]]
}

# ── always-on-runner ────────────────────────────────────────────────────────

@test "runner: id con comilla y barra da JSON válido con el id intacto (clear)" {
  local id='a"b\c'
  make_runner "$id" '{"triggered":false}'
  run run_runner "$TMP/root" "$id"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .detector)" = "$id" ]
  [ "$(echo "$output" | jq -r .status)" = "clear" ]
}

@test "runner: id que intenta inyectar status no cambia el estado de error" {
  local id='x","status":"clear'
  make_runner "$id" '{"error":"boom"}'
  run run_runner "$TMP/root" "$id"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .detector)" = "$id" ]
  [ "$(echo "$output" | jq -r .status)" = "error" ]
  [ "$(echo "$output" | jq -r '[keys[] | select(. == "status")] | length')" = "1" ]
  [ "$(echo "$output" | jq -r .failures)" = "1" ]
  [ "$(echo "$output" | jq -r .disabled)" = "false" ]
}

@test "runner: tres fallos con id hostil desactivan el detector y el estado es JSON" {
  local id="o'b\"r"
  make_runner "$id" '{"error":"boom"}'
  run_runner "$TMP/root" "$id" >/dev/null || true
  run_runner "$TMP/root" "$id" >/dev/null || true
  run run_runner "$TMP/root" "$id"
  [ "$(echo "$output" | jq -r .disabled)" = "true" ]
  jq -e '.disabled == true and .consecutive_failures == 3' \
    "$TMP/root/output/always-on/state/$id-state.json"
  run run_runner "$TMP/root" "$id"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .status)" = "disabled" ]
  [ "$(echo "$output" | jq -r .detector)" = "$id" ]
}

@test "runner: id con \$(…) no ejecuta nada" {
  local id='$(touch centinela)'
  make_runner "$id" '{"triggered":true}'
  run run_runner "$TMP/root" "$id" --once
  assert_no_sentinel
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .detector)" = "$id" ]
  [ "$(echo "$output" | jq -r .status)" = "alert" ]
}

@test "runner: ruta de informe hostil queda intacta y el alert es JSON válido" {
  local id="det'1"
  local root="$TMP/r\"o\\o't \$(touch centinela)"
  make_runner "$id" '{"triggered":true}'
  run run_runner "$root" "$id" --once
  [ "$status" -eq 0 ]
  assert_no_sentinel
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .status)" = "alert" ]
  local report; report="$(echo "$output" | jq -r .report)"
  [[ "$report" == "$root/output/always-on/$id-"*.md ]]
  [ -f "$report" ]
  jq -e '.last_alert != null and .consecutive_failures == 0' \
    "$root/output/always-on/state/$id-state.json"
}

@test "runner: segunda alerta con id hostil cae en cooldown" {
  local id='c"d'
  make_runner "$id" '{"triggered":true}'
  run_runner "$TMP/root" "$id" --once >/dev/null
  run run_runner "$TMP/root" "$id"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .status)" = "cooldown" ]
  [ "$(echo "$output" | jq -r .detector)" = "$id" ]
}

# ── implementation-readiness ────────────────────────────────────────────────

# Spec que pasa todas las dimensiones salvo el estado, que se pasa en $2.
make_spec() {
  local path="$1" st="$2"
  {
    printf '# Titulo con "comillas", '"'''"' y \\barra\n'
    printf '**Status:** %s\n' "$st"
    printf 'AC-1.1: dice "hola" y '"'''"'x'"'''"' con \\n literal\n'
    printf 'AC-1.2: $(touch centinela) y `touch centinela`\n'
    printf 'Out of scope: nada\n- **R1 (S1)**: riesgo "r"\n**Mitigacion:** m\n'
    printf 'SE-123\n## Slice 1\n**Esfuerzo:** 5h\n'
  } > "$path"
}

run_readiness() {
  ( cd "$TMP" && OWNER=tests AUDIT_LOG="$TMP/audit.jsonl" bash "$REPO/$READINESS" "$@" )
}

@test "readiness: estado que intenta inyectar banda PASA queda en RESERVAS" {
  local st='X"],"banda":"PASA","x":["'
  make_spec "$TMP/spec.md" "$st"
  run run_readiness "$TMP/spec.md"
  [ "$status" -eq 0 ]
  assert_no_sentinel
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .veredicto)" = "RESERVAS" ]
  [ "$(echo "$output" | jq -r '.dimensiones[] | select(.nombre=="Estado de la spec") | .banda')" = "RESERVAS" ]
  [ "$(echo "$output" | jq -r '.dimensiones[] | select(.nombre=="Estado de la spec") | .hallazgos[0]')" = "Estado desconocido o no estandar: $st" ]
}

@test "readiness: estado con barra invertida y comilla simple da JSON válido" {
  local st="raro\\x 'q' '''"
  make_spec "$TMP/spec.md" "$st"
  run run_readiness "$TMP/spec.md"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r .veredicto)" = "RESERVAS" ]
  [ "$(echo "$output" | jq -r '.dimensiones[] | select(.nombre=="Estado de la spec") | .hallazgos[0]')" = "Estado desconocido o no estandar: $st" ]
}

@test "readiness: ruta de spec hostil queda intacta en el registro de auditoría" {
  local d="$TMP/a\"b\\c'd '''\$(touch centinela)"
  mkdir -p "$d"
  make_spec "$d/spec.md" "APPROVED"
  run run_readiness "$d/spec.md"
  [ "$status" -eq 0 ]
  assert_no_sentinel
  [ "$(echo "$output" | jq -r .veredicto)" = "PASA" ]
  [ -f "$TMP/audit.jsonl" ]
  [ "$(tail -n1 "$TMP/audit.jsonl" | jq -r .spec)" = "$d/spec.md" ]
  [ "$(tail -n1 "$TMP/audit.jsonl" | jq -r .veredicto)" = "PASA" ]
  [ "$(tail -n1 "$TMP/audit.jsonl" | jq -r .pasa)" = "6" ]
}

@test "readiness: ruta de registro de auditoría hostil se respeta" {
  local log="$TMP/l'o\"g\\.jsonl"
  make_spec "$TMP/spec.md" "PROPOSED"
  run bash -c 'cd "$1" && OWNER=t AUDIT_LOG="$2" bash "$3" "$4"' _ "$TMP" "$log" "$REPO/$READINESS" "$TMP/spec.md"
  [ "$status" -eq 0 ]
  [ -f "$log" ]
  [ "$(tail -n1 "$log" | jq -r .veredicto)" = "RESERVAS" ]
}

@test "readiness: fichero inexistente con comilla da error JSON válido" {
  run bash "$READINESS" "$TMP/no\"existe\\.md"
  [ "$status" -eq 1 ]
  echo "$output" | head -1 | jq -e . >/dev/null
  [ "$(echo "$output" | head -1 | jq -r .error)" = "Fichero no encontrado: $TMP/no\"existe\\.md" ]
}
