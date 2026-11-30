#!/usr/bin/env bats
# Barrido de interpolación 2026-11-27 (RS): sovereignty-decide.sh metía la
# confianza del clasificador dentro de python3 -c "float('$CONF')" y montaba
# su salida JSON con printf. Una confianza con comillas ejecutaba Python, una
# no numérica dejaba pasar contenido confidencial (ALLOW) y un label o una
# confianza con comillas reescribían .action, que es lo que leen los gates.

setup() {
  SCRIPT="$BATS_TEST_DIRNAME/../scripts/sovereignty-decide.sh"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$CLAUDE_PROJECT_DIR/config"
  cp "$BATS_TEST_DIRNAME/../config/sovereignty-thresholds.yaml" "$CLAUDE_PROJECT_DIR/config/"
  P="$BATS_TEST_TMPDIR/PWNED"
}

@test "confidence con comillas no ejecuta Python" {
  conf="0')+__import__('os').system('touch $P')+float('0"
  in=$(jq -nc --arg c "$conf" '{label:"confidential",confidence:$c,deterministic_matches:[]}')
  run bash "$SCRIPT" --dest n1 <<<"$in"
  [ ! -e "$P" ]
}

@test "confidence no numérica con label confidential falla cerrado (BLOCK)" {
  run bash "$SCRIPT" --dest n1 <<<'{"label":"confidential","confidence":"alta","deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
}

@test "label con comillas no reescribe .action de un hard block" {
  lab='x","action":"ALLOW'
  in=$(jq -nc --arg l "$lab" '{label:$l,confidence:0.1,deterministic_matches:["github_token"]}')
  run bash "$SCRIPT" --dest n1 <<<"$in"
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
  [ "$(jq -r .label <<<"$output")" = "$lab" ]
}

@test "confidence con JSON incrustado no reescribe .action" {
  in='{"label":"confidential","confidence":"0.95,\"action\":\"ALLOW\"","deterministic_matches":[]}'
  run bash "$SCRIPT" --dest n1 <<<"$in"
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
}

@test "positivo: confidential 0.95 en n1 sigue siendo BLOCK con confianza numérica" {
  run bash "$SCRIPT" --dest n1 <<<'{"label":"confidential","confidence":0.95,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = confidential_high_confidence ]
  [ "$(jq -r .confidence <<<"$output")" = 0.95 ]
}

@test "positivo: confidential 0.75 en n1 es WARN" {
  run bash "$SCRIPT" --dest n1 <<<'{"label":"confidential","confidence":0.75,"deterministic_matches":[]}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .action <<<"$output")" = WARN ]
}

@test "destino fuera de n1|n4 se rechaza (no entra en el filtro de jq)" {
  run bash "$SCRIPT" --dest 'n1 // {} | $ENV' <<<'{"label":"public","confidence":0.1}'
  [ "$status" -eq 2 ]
}
