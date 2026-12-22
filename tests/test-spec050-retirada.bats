#!/usr/bin/env bats
# Cierre de la retirada de SPEC-050 (motor de reacciones).
# Ref: docs/propuestas/SPEC-050-reaction-engine.md
# Ref: docs/propuestas/LOG.d/README.md (SE-500 S1: LOG.d solo admite SE-NNN)

setup() {
  set -uo pipefail
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  INDEX="$ROOT/vault/00-Index/Specs.md"
  VIEW="$ROOT/scripts/planning-view.py"
  TMPDIR_050="$(mktemp -d)"
  mkdir -p "$TMPDIR_050/docs/propuestas/LOG.d"
  cp "$ROOT/docs/propuestas/LOG.md" "$TMPDIR_050/docs/propuestas/"
}

teardown() {
  rm -f "$TMPDIR_050"/docs/propuestas/LOG.d/* "$TMPDIR_050"/docs/propuestas/LOG.md
  rmdir "$TMPDIR_050/docs/propuestas/LOG.d" "$TMPDIR_050/docs/propuestas" \
    "$TMPDIR_050/docs" "$TMPDIR_050"
}

@test "SPEC-050 consta como RETIRED" {
  grep -q '^status: RETIRED$' "$ROOT/docs/propuestas/SPEC-050-reaction-engine.md"
}

@test "el índice de specs del vault no enlaza la spec retirada" {
  [ -f "$INDEX" ]
  run grep -c 'SPEC-050-reaction-engine' "$INDEX"
  [ "$status" -ne 0 ]
  [ "$output" = "0" ]
}

@test "el recuento del índice coincide con sus enlaces" {
  declared="$(sed -nE 's/^([0-9]+) especificaciones tecnicas\.$/\1/p' "$INDEX")"
  linked="$(grep -c '^- !\[\[' "$INDEX")"
  [ -n "$declared" ]
  [ "$declared" -eq "$linked" ]
}

@test "las specs vecinas siguen enlazadas en el índice (boundary: 049 y 051)" {
  for spec in SPEC-049-depth-adjustable-review SPEC-051-session-state-machine; do
    grep -qF "![[docs/propuestas/$spec]]" "$INDEX"
    [ -f "$ROOT/docs/propuestas/$spec.md" ]
  done
}

@test "el motor retirado no queda en el árbol (missing: script, core y reglas)" {
  [ ! -e "$ROOT/scripts/reaction-engine.sh" ]
  [ ! -e "$ROOT/scripts/reaction-engine-core.py" ]
  [ ! -e "$ROOT/.opencode/reaction-rules.yaml" ]
}

@test "error: un fragmento LOG.d para SPEC-050 es inválido y rompe la validación" {
  printf '## 2026-12-21 SPEC-050 RETIRED\n' \
    > "$TMPDIR_050/docs/propuestas/LOG.d/SPEC-050-RETIRED.md"
  run python3 "$VIEW" --root "$TMPDIR_050" check
  [ "$status" -eq 1 ]
  [[ "$output" == *"nombre de fragmento inválido"*"SPEC-050-RETIRED.md"* ]]
}

@test "invalid: log-entry rechaza el id SPEC-050 y no escribe nada (empty LOG.d)" {
  run python3 "$VIEW" --root "$TMPDIR_050" log-entry SPEC-050 RETIRED --date 2026-12-21
  [ "$status" -eq 2 ]
  [ -z "$(ls -A "$TMPDIR_050/docs/propuestas/LOG.d")" ]
}

@test "boundary: con LOG.d empty la validación pasa (control del caso de error)" {
  run python3 "$VIEW" --root "$TMPDIR_050" check
  [ "$status" -eq 0 ]
  [[ "$output" != *"FAIL"* ]]
}

@test "zero consumidores activos del motor retirado" {
  run git -C "$ROOT" grep -lE 'reaction-engine-core|scripts/reaction-engine\.sh|reaction-rules\.yaml' \
    -- scripts .claude .opencode .github tests/evals
  [ "$status" -eq 1 ]
  [[ "$output" != *"reaction"* ]]
}

@test "SPEC-051 no declara dependencias del motor retirado" {
  SPEC051="$ROOT/docs/propuestas/SPEC-051-session-state-machine.md"
  [ -s "$SPEC051" ]
  run grep -niE 'SPEC-050|reaction|reacci' "$SPEC051"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "ninguna otra propuesta depende del motor retirado" {
  run git -C "$ROOT" grep -niE 'SPEC-050|reaction.engine|reaction_retries' -- \
    docs/propuestas ':!docs/propuestas/SPEC-050-reaction-engine.md' \
    ':!docs/propuestas/INDEX.md'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}
