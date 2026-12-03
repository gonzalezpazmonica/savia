#!/usr/bin/env bats
# Ref: .claude/hooks/re-anchor-redlines.sh (SPEC-193 Capa C, Componente 11)
# Clase L2: un dato nunca forma parte del texto de un programa. El hook llevaba
# su estado con python3 -c "… '$STATE_FILE' … $TURN_COUNT … '$SESSION_ID' …":
# una comilla en session_id, en HOME o en CLAUDE_PROJECT_DIR cambiaba el
# programa, y un turn_count/anchor_count no entero en el fichero de estado se
# evaluaba como código (Python o aritmética de bash, clase L1). Fallo cerrado:
# un contador no entero se reinicia a 0 y el re-anclaje sigue funcionando.

setup() {
  ROOT_REAL="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="$ROOT_REAL/.claude/hooks/re-anchor-redlines.sh"
  BASE="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  export HOME="$BASE/home"
  export CLAUDE_PROJECT_DIR="$BASE/proj"
  mkdir -p "$HOME" "$CLAUDE_PROJECT_DIR"
  unset SAVIA_HARDENING SAVIA_RE_ANCHOR_INTERVAL SAVIA_HARDENING_LOG
  cd "$BASE"
}

teardown() { cd /; }

# Nombre del fichero de estado, con el mismo saneado que el hook.
state_file() { local s="$1"; printf '%s/.savia/re-anchor-state/%s.json' "$HOME" "${s//[^a-zA-Z0-9_-]/_}"; }
telemetry() { printf '%s/output/context-hardening-telemetry.jsonl' "$CLAUDE_PROJECT_DIR"; }

run_hook() { jq -cn --arg s "$1" '{session_id: $s}' | bash "$HOOK"; }

run_turns() {
  local sid="$1" n="$2" i
  for ((i = 0; i < n; i++)); do run_hook "$sid" 2>/dev/null; done
}

seed_state() {
  mkdir -p "$HOME/.savia/re-anchor-state"
  printf '%s' "$2" > "$(state_file "$1")"
}

no_sentinel() {
  [ ! -e "$BASE/centinela" ]
  [ ! -e "$CLAUDE_PROJECT_DIR/centinela" ]
  [ ! -e "$ROOT_REAL/centinela" ]
}

@test "session_id con comilla y código Python: no ejecuta y la telemetría guarda el dato" {
  local sid="x'; import os; os.system('touch centinela') #"
  run_turns "$sid" 15
  no_sentinel
  run jq -e '.turn_count == 15 and .anchor_count == 1' "$(state_file "$sid")"
  [ "$status" -eq 0 ]
  run jq -s -e --arg s "$sid" 'length == 1 and .[0].session == $s and .[0].decision == "ANCHOR_INJECTED"' "$(telemetry)"
  [ "$status" -eq 0 ]
}

@test "session_id de triple comilla: estado y telemetría son JSON válido" {
  local sid="'''"
  run_turns "$sid" 15
  no_sentinel
  run jq -e '.turn_count == 15' "$(state_file "$sid")"
  [ "$status" -eq 0 ]
  run jq -s -e --arg s "$sid" 'length == 1 and .[0].session == $s and .[0].turn_count == 15' "$(telemetry)"
  [ "$status" -eq 0 ]
}

@test "turn_count '1+999' no salta: se reinicia y cuenta desde 1" {
  seed_state s1 '{"turn_count": "1+999", "anchor_count": 0}'
  run_hook s1
  run jq -e '.turn_count == 1 and .anchor_count == 0' "$(state_file s1)"
  [ "$status" -eq 0 ]
}

@test "turn_count con __import__('os') no ejecuta y se reinicia" {
  seed_state s2 "{\"turn_count\": \"__import__('os').system('touch centinela')\", \"anchor_count\": 0}"
  run_hook s2
  no_sentinel
  run jq -e '.turn_count == 1' "$(state_file s2)"
  [ "$status" -eq 0 ]
}

@test "anchor_count '4+1' no pone el contador al tope: el turno 15 reancla" {
  seed_state s3 '{"turn_count": 14, "anchor_count": "4+1"}'
  run run_hook s3
  [[ "$output" == *"RE-ANCHOR L1-L5"* ]]
  run jq -e '.turn_count == 15 and .anchor_count == 1' "$(state_file s3)"
  [ "$status" -eq 0 ]
}

@test "anchor_count con __import__('os') no ejecuta y el turno 15 reancla" {
  seed_state s4 "{\"turn_count\": 14, \"anchor_count\": \"__import__('os').system('touch centinela')\"}"
  run run_hook s4
  no_sentinel
  [[ "$output" == *"RE-ANCHOR L1-L5"* ]]
  run jq -e '.anchor_count == 1' "$(state_file s4)"
  [ "$status" -eq 0 ]
}

@test "contador fuera de rango (más de 6 cifras) se trata como no entero" {
  seed_state s5 '{"turn_count": 14, "anchor_count": 10000000}'
  run run_hook s5
  [[ "$output" == *"RE-ANCHOR L1-L5"* ]]
}

@test "fichero de estado corrupto (no JSON) se reinicia" {
  seed_state s6 '{no json'
  run_hook s6
  run jq -e '.turn_count == 1 and .anchor_count == 0' "$(state_file s6)"
  [ "$status" -eq 0 ]
}

@test "HOME y CLAUDE_PROJECT_DIR con comilla: el estado avanza y el turno 15 reancla" {
  export HOME="$BASE/ho'me"
  export CLAUDE_PROJECT_DIR="$BASE/pro'j"
  mkdir -p "$HOME" "$CLAUDE_PROJECT_DIR"
  run_turns q 14
  run run_hook q
  [[ "$output" == *"RE-ANCHOR L1-L5"* ]]
  run jq -e '.turn_count == 15 and .anchor_count == 1' "$(state_file q)"
  [ "$status" -eq 0 ]
  run jq -s -e 'length == 1 and .[0].turn_count == 15' "$(telemetry)"
  [ "$status" -eq 0 ]
}

@test "SAVIA_RE_ANCHOR_INTERVAL hostil no ejecuta (L1) y cae al intervalo 15" {
  export SAVIA_RE_ANCHOR_INTERVAL="HOME[\$(touch $BASE/centinela)]"
  seed_state s7 '{"turn_count": 14, "anchor_count": 0}'
  run run_hook s7
  no_sentinel
  [[ "$output" == *"RE-ANCHOR L1-L5"* ]]
}

@test "valores normales: mismo formato de estado y telemetría" {
  run_turns n 15
  run jq -c -S . "$(state_file n)"
  [ "$output" = '{"anchor_count":1,"turn_count":15}' ]
  run jq -c '[keys_unsorted, .layer, .hook, .decision, .evidence, .session, .turn_count, .anchor_count]' "$(telemetry)"
  [ "$output" = '[["ts","layer","hook","decision","evidence","session","turn_count","anchor_count"],"C","re-anchor-redlines","ANCHOR_INJECTED","turn=15 anchor_count=1","n",15,1]' ]
}

@test "valores normales: con el tope alcanzado registra ANCHOR_CAP_REACHED sin reanclar" {
  seed_state c '{"turn_count": 74, "anchor_count": 5}'
  run run_hook c
  [[ "$output" != *"RE-ANCHOR L1-L5"* ]]
  run jq -c '[keys_unsorted, .decision, .evidence, .session, .turn_count]' "$(telemetry)"
  [ "$output" = '[["ts","layer","hook","decision","evidence","session","turn_count"],"ANCHOR_CAP_REACHED","max anchors=5","c",75]' ]
  run jq -e '.turn_count == 75 and .anchor_count == 5' "$(state_file c)"
  [ "$status" -eq 0 ]
}
