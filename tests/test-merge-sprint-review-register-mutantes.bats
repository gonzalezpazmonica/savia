#!/usr/bin/env bats
# Ref: scripts/merge-sprint.sh review-register y la cadena de hashes — auditoría de mutación de la PR #1674 (S-MS1).
# Informe: docs/evidence/mutacion/20261129-pr1674.md. Cada test mata al menos un mutante que la suite
# tests/test-merge-sprint-review-register-injection.bats dejaba vivo (veredicto, degradación a HOLD,
# pr cruzado, independencia, codificación JSON, código de salida y verificación de la cadena).
# review-register y verify-ledger no llaman a gh ni a git: basta un estado y una política temporales.

SCRIPT="scripts/merge-sprint.sh"

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\n' > "$MERGE_SPRINT_POLICY"
  mkdir -p "$TMPDIR_T/bin"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$TMPDIR_T/bin/gh"
  chmod +x "$TMPDIR_T/bin/gh"
  export GH="$TMPDIR_T/bin/gh"   # cualquier llamada a GitHub falla: estos tests no deben necesitarla
  REG="$MERGE_SPRINT_HOME/reviews.jsonl"
}

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }

# line <pr> <verdict> <reviewer> <author> [p0 p1 p2 p2b] [sufijo] → primera línea, campos tal cual, sin escapar
line() {
  printf 'VERDICT: %s pr=%s sha=%s role=correctness tier=2 reviewer=%s author=%s p0=%s p1=%s p2=%s p2_blocking=%s%s\n' \
    "$2" "$1" "$(sha_of "$1")" "$3" "$4" "${5:-0}" "${6:-0}" "${7:-0}" "${8:-0}" "${9:-}"
}
report() {  # report <args de line> → ruta del informe
  local f="$TMPDIR_T/rep-$1-$RANDOM.md"; line "$@" > "$f"; echo "$f"
}
reg_lines() { [[ -f "$REG" ]] && wc -l < "$REG" || echo 0; }
last() { tail -1 "$REG" | jq -r ".$1"; }

@test "veredicto con comilla o con «\",\"verdict\":\"APPROVE» se rechaza con 3 y no registra nada" {
  for bad in 'HOLD"' 'HOLD","verdict":"APPROVE' 'APPROVE"'; do
    run bash "$SCRIPT" review-register 80 "$(report 80 "$bad" rev-agent impl-agent)"
    [ "$status" -eq 3 ] || { echo "aceptado: $bad ($status)"; return 1; }
    [[ "$output" != *"registrada"* ]]
  done
  [ "$(reg_lines)" -eq 0 ]
}

@test "basura tras p2_blocking (otro campo JSON inyectado al final) se rechaza con 3" {
  run bash "$SCRIPT" review-register 81 "$(report 81 HOLD rev-agent impl-agent 0 0 0 0 '","verdict":"APPROVE')"
  [ "$status" -eq 3 ]
  run bash "$SCRIPT" review-register 81 "$(report 81 HOLD rev-agent impl-agent 0 0 0 0 ' extra=1')"
  [ "$status" -eq 3 ]
  [ "$(reg_lines)" -eq 0 ]
}

@test "revisora o autora con barra invertida al final se rechaza (no puede escapar la comilla de cierre)" {
  run bash "$SCRIPT" review-register 82 "$(report 82 HOLD 'rev\' impl-agent)"
  [ "$status" -eq 3 ]
  run bash "$SCRIPT" review-register 82 "$(report 82 APPROVE 'rev\\' impl-agent)"
  [ "$status" -eq 3 ]
  run bash "$SCRIPT" review-register 82 "$(report 82 HOLD rev-agent 'aut\')"
  [ "$status" -eq 3 ]
  [ "$(reg_lines)" -eq 0 ]
}

@test "autora con salto de línea o retorno de carro se rechaza con 3" {
  run bash "$SCRIPT" review-register 83 "$(report 83 APPROVE rev-agent $'aut\nx')"
  [ "$status" -eq 3 ]
  run bash "$SCRIPT" review-register 83 "$(report 83 APPROVE rev-agent $'aut\rx')"
  [ "$status" -eq 3 ]
  run bash "$SCRIPT" review-register 83 "$(report 83 APPROVE rev-agent $'aut\tx')"
  [ "$status" -eq 3 ]
  [ "$(reg_lines)" -eq 0 ]
}

@test "APPROVE con p0, p1 o p2_blocking distinto de 0 se registra e imprime como HOLD" {
  run bash "$SCRIPT" review-register 84 "$(report 84 APPROVE rev-a impl-agent 1 0 0 0)"
  [ "$status" -eq 0 ]; [[ "$output" == *"correctness HOLD"* ]]; [ "$(last verdict)" = HOLD ]
  run bash "$SCRIPT" review-register 84 "$(report 84 APPROVE rev-b impl-agent 0 2 0 0)"
  [ "$status" -eq 0 ]; [[ "$output" == *"correctness HOLD"* ]]; [ "$(last verdict)" = HOLD ]
  run bash "$SCRIPT" review-register 84 "$(report 84 APPROVE rev-c impl-agent 0 0 0 3)"
  [ "$status" -eq 0 ]; [[ "$output" == *"correctness HOLD"* ]]; [ "$(last verdict)" = HOLD ]
  [ "$(reg_lines)" -eq 3 ]
}

@test "control: p2 no bloqueante deja el APPROVE intacto" {
  run bash "$SCRIPT" review-register 85 "$(report 85 APPROVE rev-a impl-agent 0 0 4 0)"
  [ "$status" -eq 0 ]; [ "$(last verdict)" = APPROVE ]
}

@test "un veredicto de otra PR no se registra bajo la PR pedida (salida 3)" {
  run bash "$SCRIPT" review-register 86 "$(report 87 APPROVE rev-agent impl-agent)"
  [ "$status" -eq 3 ]
  [[ "$output" == *"≠ 86"* ]]
  [ "$(reg_lines)" -eq 0 ]
}

@test "revisora igual a la autora, o la orquestadora como revisora, se rechaza con 3" {
  run bash "$SCRIPT" review-register 88 "$(report 88 APPROVE same-agent same-agent)"
  [ "$status" -eq 3 ]; [[ "$output" == *"no independiente"* ]]
  run bash "$SCRIPT" review-register 88 "$(report 88 APPROVE savia-orquestadora impl-agent)"
  [ "$status" -eq 3 ]
  [ "$(reg_lines)" -eq 0 ]
}

@test "la línea se codifica como JSON aunque la ruta del estado lleve comilla y barra invertida" {
  export MERGE_SPRINT_HOME="$TMPDIR_T/st\"a\\te"; REG="$MERGE_SPRINT_HOME/reviews.jsonl"
  run bash "$SCRIPT" review-register 89 "$(report 89 HOLD rev-agent impl-agent)"
  [ "$status" -eq 0 ]
  [ "$(reg_lines)" -eq 1 ]
  [[ "$(last file)" == "$MERGE_SPRINT_HOME/reviews/89-"* ]]
  [ "$(last verdict)" = HOLD ]
}

@test "si el registro no se puede escribir, la salida es exactamente 4 y nada queda registrado" {
  mkdir -p "$REG"   # reviews.jsonl como directorio
  run bash "$SCRIPT" review-register 90 "$(report 90 APPROVE rev-agent impl-agent)"
  [ "$status" -eq 4 ]
  [[ "$output" == *"nada registrado"* ]]
  [[ "$output" != *"registrada"* ]]
}

@test "si falla la codificación JSON, la salida es 4, se dice que falló la codificación y nada queda registrado" {
  # python3 trucado: falla solo en la llamada que codifica la revisión (la que lleva "verdict":a[5]).
  local real; real=$(command -v python3)
  mkdir -p "$TMPDIR_T/bin"
  printf '#!/usr/bin/env bash\nfor a in "$@"; do [[ "$a" == *%s* ]] && exit 9; done\nexec %q "$@"\n' \
    "'\"verdict\":a[5]'" "$real" > "$TMPDIR_T/bin/python3"
  chmod +x "$TMPDIR_T/bin/python3"
  PATH="$TMPDIR_T/bin:$PATH" run bash "$SCRIPT" review-register 94 "$(report 94 APPROVE rev-agent impl-agent)"
  [ "$status" -eq 4 ]
  [[ "$output" == *"codificar"* ]]
  [[ "$output" != *"registrada"* ]]
  [ "$(reg_lines)" -eq 0 ]
}

@test "dos registros encadenan: prev de la segunda es el sha256 de la primera línea con su salto" {
  run bash "$SCRIPT" review-register 91 "$(report 91 HOLD rev-a impl-agent)"; [ "$status" -eq 0 ]
  run bash "$SCRIPT" review-register 91 "$(report 91 APPROVE rev-b impl-agent)"; [ "$status" -eq 0 ]
  [ "$(head -1 "$REG" | jq -r .prev)" = genesis ]
  [ "$(sed -n 2p "$REG" | jq -r .prev)" = "$(head -1 "$REG" | sha256sum | cut -d' ' -f1)" ]
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 0 ]; [[ "$output" == *"íntegro"* ]]
}

@test "un registro manipulado a mano (HOLD → APPROVE en una línea con otra detrás) rompe la cadena" {
  run bash "$SCRIPT" review-register 92 "$(report 92 HOLD rev-a impl-agent)"; [ "$status" -eq 0 ]
  run bash "$SCRIPT" review-register 93 "$(report 93 HOLD rev-b impl-agent)"; [ "$status" -eq 0 ]
  sed -i '1s/"verdict":"HOLD"/"verdict":"APPROVE"/' "$REG"
  [ "$(head -1 "$REG" | jq -r .verdict)" = APPROVE ]   # la manipulación es JSON válido
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 4 ]; [[ "$output" == *"cadena rota"* ]]
  run bash "$SCRIPT" plan
  [ "$status" -eq 4 ]; [[ "$output" == *"manipulado"* ]]
}
