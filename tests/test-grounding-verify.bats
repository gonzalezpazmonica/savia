#!/usr/bin/env bats
# grounding-verify.sh: los IDs de grounding se comparan completos, no por subcadena/regex.
# Auditoría verificacion-hechos P1-2.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/grounding-verify.sh"
  T=$(mktemp -d)
}
teardown() { rm -rf "$T"; }

@test "id exacto presente: PASS" {
  echo '{"id":"event-1","type":"tool"}' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"event-1"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 0 ]
}

@test "prefijo de otro id (event-1 vs event-10): REJECT" {
  echo '{"id":"event-10"}' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"event-1"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "regex en el id no casa (event-.*): REJECT" {
  echo '{"id":"event-10"}' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"event-.*"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "id aparece solo como valor de otro campo: REJECT" {
  echo '{"id":"x1","note":"event-1"}' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"event-1"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "trace con línea no JSON: REJECT" {
  printf '{"id":"event-1"}\nbasura\n' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"event-1"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "groundings array con id inexistente: REJECT" {
  echo '{"id":"a"}' > "$T/t.jsonl"
  echo '{"grounded":true,"groundings":[{"id":"a"},{"id":"b"}]}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}
