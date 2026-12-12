#!/usr/bin/env bats
# test-aud2-gates-coste.bats — arreglos de la auditoría externa (gates de coste).
# Cada test reproduce la entrada exacta del hallazgo; todo en directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  T="$(mktemp -d)"
  export REPO_ROOT T
}

teardown() {
  chmod -R u+rw "$T" 2>/dev/null || true
  rm -rf "$T"
}

# ── P1 acceptance-cost.sh propaga el fallo del agregador ──
@test "acceptance-cost.sh --format json con --days invalido sale distinto de 0" {
  run bash "$REPO_ROOT/scripts/acceptance-cost.sh" --format json --days oops
  [[ "$status" -ne 0 ]]
}

@test "acceptance-cost.sh markdown con --days invalido sale distinto de 0 y no anuncia informe" {
  run bash "$REPO_ROOT/scripts/acceptance-cost.sh" --days oops
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"Informe acceptance-cost escrito"* ]]
}

# ── P1 token-meter ──
@test "token-meter con superficie JSON invalida sale distinto de 0" {
  run python3 "$REPO_ROOT/scripts/token-meter.py" --session audit --surface not-json
  [[ "$status" -ne 0 ]]
}

@test "token-meter con --surface-file inexistente sale distinto de 0" {
  run python3 "$REPO_ROOT/scripts/token-meter.py" --session audit --surface-file "$T/no-existe.json"
  [[ "$status" -ne 0 ]]
}

@test "token-meter con superficie vacia explicita sigue saliendo 0" {
  run python3 "$REPO_ROOT/scripts/token-meter.py" --session audit --surface '[]'
  [[ "$status" -eq 0 ]]
  [[ "$output" == *'"total_tokens": 0'* ]]
}

# ── P1 token-estimator con fichero ilegible ──
@test "token-estimator con fichero ilegible falla en vez de estimar 0" {
  [[ "$(id -u)" -ne 0 ]] || skip "root lee cualquier fichero"
  head -c 400 /dev/zero | tr '\0' 'a' > "$T/f.md"
  chmod 000 "$T/f.md"
  run bash "$REPO_ROOT/scripts/token-estimator.sh" "$T/f.md" --budget 1
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"Est.tokens: 0"* ]]
}

# ── P2 agregador: marcar fuentes ausentes y filas descartadas ──
@test "agg marca fuentes ausentes y no presenta ceros como datos" {
  run python3 "$REPO_ROOT/scripts/acceptance-cost-agg.py" --runs "$T/a.jsonl" --audit "$T/b.jsonl" --json
  [[ "$status" -eq 0 ]]
  echo "$output" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert len(d['sources_missing']) == 2, d
assert d['no_data'] is True, d
"
}

@test "agg cuenta las lineas JSON invalidas descartadas" {
  printf '{broken}\n' > "$T/r.jsonl"
  : > "$T/a.jsonl"
  run python3 "$REPO_ROOT/scripts/acceptance-cost-agg.py" --runs "$T/r.jsonl" --audit "$T/a.jsonl" --json
  echo "$output" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d['discarded_rows'] == 1, d
assert d['sources_missing'] == [], d
"
}

# ── P2 dag-gate-cost-checker: entrada no vacia sin seccion valida ──
@test "dag-gate-cost-checker rechaza YAML mal formado sin seccion reconocida" {
  run bash -c "printf 'stages: [BROKEN YAML\n' | bash '$REPO_ROOT/scripts/dag-gate-cost-checker.sh'"
  [[ "$status" -ne 0 ]]
  [[ "$output" != *"OK: DAG vacío"* ]]
}

@test "dag-gate-cost-checker mantiene entrada vacia como OK" {
  run bash -c "printf '' | bash '$REPO_ROOT/scripts/dag-gate-cost-checker.sh'"
  [[ "$status" -eq 0 ]]
}
