#!/usr/bin/env bats
# learning-persist.sh — endurecimiento L13 (id como componente de ruta) y
# L4/L12 (evidence_hash comparado de forma literal, no como regex).
# Ref: docs/specs/SCL-002-cupula-aprendizaje.spec.md

set -uo pipefail

setup_file() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export REPO_ROOT
}

setup() {
  PERSIST="$REPO_ROOT/scripts/learning-persist.sh"
  TMPD="$(mktemp -d -t lp-id-XXXXXX)"
  VAULT="$TMPD/dome/vault"
  mkdir -p "$VAULT/learning"
  GOOD_HASH="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  OTHER_HASH="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
}

teardown() {
  [ -n "${TMPD:-}" ] && rm -rf "$TMPD"
}

# mkprop <fichero> <id> <hash>
mkprop() {
  printf -- '---\nid: %s\nprovenance: INFERRED\nlifecycle: proposed\norigin: test\ntrigger: manual\ntarget: memoria\nevidence_hash: %s\ncreated_utc: 2026-11-29T00:00:00Z\n---\n\n## Diagnóstico\n\nd\n\n## Cambio propuesto\n\nc\n\n## Destino\n\nmemoria\n' "$2" "$3" > "$1"
}

# Lista los .md escritos en la cúpula falsa fuera de learning/
outside_files() {
  find "$TMPD" -name '*.md' -newer "$TMPD/stamp" ! -path "$VAULT/learning/*" ! -name 'prop*.md'
}

run_with_id() {
  mkprop "$TMPD/prop.md" "$1" "$GOOD_HASH"
  touch "$TMPD/stamp"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
}

@test "id ../fuera: rechazado y nada escrito fuera de learning/" {
  run_with_id "../fuera"
  [ "$status" -eq 3 ]
  [[ "$output" == *"ERROR"* ]]
  [ ! -e "$VAULT/fuera.md" ]
  [ -z "$(outside_files)" ]
}

@test "id a/b: rechazado (separador de ruta)" {
  run_with_id "a/b"
  [ "$status" -eq 3 ]
  [[ "$output" == *"ERROR"* ]]
  [ ! -e "$VAULT/learning/a/b.md" ]
  [ -z "$(outside_files)" ]
}

@test "id ..: rechazado" {
  run_with_id ".."
  [ "$status" -eq 3 ]
  [[ "$output" == *"ERROR"* ]]
  [ ! -e "$VAULT/learning/...md" ]
  [ -z "$(find "$VAULT/learning" -type f)" ]
  [ -z "$(outside_files)" ]
}

@test "id con .. intercalado (x..y): rechazado" {
  run_with_id "x..y"
  [ "$status" -eq 3 ]
  [ -z "$(find "$VAULT/learning" -type f)" ]
}

@test "id vacío: rechazado" {
  printf -- '---\nid: \nevidence_hash: %s\n---\n' "$GOOD_HASH" > "$TMPD/prop.md"
  touch "$TMPD/stamp"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
  [ "$status" -eq 3 ]
  [ -z "$(find "$VAULT/learning" -type f)" ]
}

@test "evidence_hash .*: no da ALREADY frente a lección persistida con otro hash" {
  mkprop "$TMPD/prop1.md" "LP-20261129-abc123" "$OTHER_HASH"
  run bash "$PERSIST" --file "$TMPD/prop1.md" --vault "$VAULT"
  [ "$status" -eq 0 ]
  before=$(sha256sum "$VAULT/learning/LP-20261129-abc123.md")
  mkprop "$TMPD/prop2.md" "LP-20261129-abc123" ".*"
  run bash "$PERSIST" --file "$TMPD/prop2.md" --vault "$VAULT"
  [[ "$output" != *"ALREADY"* ]]
  [ "$status" -eq 3 ]
  [[ "$output" == *"ERROR"* ]]
  [ "$(sha256sum "$VAULT/learning/LP-20261129-abc123.md")" = "$before" ]
}

@test "id LP normal y hash hex: persiste y la segunda vez da ALREADY" {
  mkprop "$TMPD/prop.md" "LP-20261129-abc123" "$GOOD_HASH"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PERSISTED: learning/LP-20261129-abc123.md"* ]]
  grep -q "^  evidence_hash: $GOOD_HASH$" "$VAULT/learning/LP-20261129-abc123.md"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ALREADY"* ]]
}

@test "hash con prefijo sha256: aceptado" {
  mkprop "$TMPD/prop.md" "LP-forzado" "sha256:$GOOD_HASH"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
  [ "$status" -eq 0 ]
  [ -f "$VAULT/learning/LP-forzado.md" ]
}

@test "vault con enlace learning/ hacia fuera: rechazado" {
  rmdir "$VAULT/learning"
  mkdir -p "$TMPD/elsewhere"
  ln -s "$TMPD/elsewhere" "$VAULT/learning"
  mkprop "$TMPD/prop.md" "LP-20261129-abc123" "$GOOD_HASH"
  run bash "$PERSIST" --file "$TMPD/prop.md" --vault "$VAULT"
  [ "$status" -eq 3 ]
  [ -z "$(ls -A "$TMPD/elsewhere")" ]
}
