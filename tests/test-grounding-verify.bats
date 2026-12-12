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

# Revisión r1 P2: ids con salto de línea no se trocean
@test "grounded_on con salto de línea no se trocea: REJECT" {
  printf '{"id":"a"}\n{"id":"b"}\n' > "$T/t.jsonl"
  printf '%s\n' '{"grounded":true,"grounded_on":"a\nb"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "groundings[].id con salto de línea no se trocea: REJECT" {
  printf '{"id":"a"}\n{"id":"b"}\n' > "$T/t.jsonl"
  printf '%s\n' '{"grounded":true,"groundings":[{"id":"a\nb"}]}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "id con salto de línea que sí existe completo en el trace: PASS" {
  printf '%s\n' '{"id":"a\nb"}' > "$T/t.jsonl"
  printf '%s\n' '{"grounded":true,"grounded_on":"a\nb"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 0 ]
}

# Revisión r1 P2 no bloqueante: registros que no son objetos
@test "trace con registro array: REJECT" {
  printf '{"id":"a"}\n[1,2]\n' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"a"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}

@test "trace con registro string: REJECT" {
  printf '{"id":"a"}\n"x"\n' > "$T/t.jsonl"
  echo '{"grounded":true,"grounded_on":"a"}' > "$T/v.json"
  run bash "$SCRIPT" "$T/t.jsonl" "$T/v.json"
  [ "$status" -eq 2 ]
}
