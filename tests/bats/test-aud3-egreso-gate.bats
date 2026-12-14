#!/usr/bin/env bats
# test-aud3-egreso-gate.bats — arreglos de la auditoría externa de egreso
# (egress-gate.sh). Todo en una raíz temporal; sin red.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  GATE="$REPO_ROOT/scripts/egress-gate.sh"
  export PROJECT_ROOT="$BATS_TEST_TMPDIR/root"
  mkdir -p "$PROJECT_ROOT/output"
  unset EGRESS_ALLOWLIST SAVIA_ISOLATED_MODE SAVIA_EGRESS_GATE
}

# ── P1: sin política no se concede nada ni se escribe nada ────────────────────

@test "aud3 P1: check sin política deniega y no crea el fichero" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/pol/egress.yaml"
  mkdir -p "$BATS_TEST_TMPDIR/pol"
  run bash "$GATE" check github.com
  [ "$status" -eq 1 ]
  [ ! -e "$EGRESS_ALLOWLIST" ]
}

@test "aud3 P1: status sin política no la inicializa" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/pol/egress.yaml"
  mkdir -p "$BATS_TEST_TMPDIR/pol"
  run bash "$GATE" status
  [ ! -e "$EGRESS_ALLOWLIST" ]
}

@test "aud3 P1: init crea la política y check la usa" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/pol/egress.yaml"
  run bash "$GATE" init
  [ "$status" -eq 0 ]
  [ -f "$EGRESS_ALLOWLIST" ]
  run bash "$GATE" check github.com
  [ "$status" -eq 0 ]
}

@test "aud3 P1: init no reemplaza una política existente ni sigue enlaces" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/pol/egress.yaml"
  mkdir -p "$BATS_TEST_TMPDIR/pol"
  printf 'domains: []\n' > "$EGRESS_ALLOWLIST"
  run bash "$GATE" init
  [ "$status" -eq 1 ]
  [ "$(cat "$EGRESS_ALLOWLIST")" = "domains: []" ]
  command rm "$EGRESS_ALLOWLIST"
  printf 'objetivo\n' > "$BATS_TEST_TMPDIR/pol/destino"
  ln -s "$BATS_TEST_TMPDIR/pol/destino" "$EGRESS_ALLOWLIST"
  run bash "$GATE" init
  [ "$status" -eq 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/pol/destino")" = "objetivo" ]
}

# ── P2: validación completa del documento ─────────────────────────────────────

@test "aud3 P2: un elemento inválido invalida la política con independencia del orden" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains:\n  - 5\n  - domain: github.com\n    protocols: [https]\n' > "$EGRESS_ALLOWLIST"
  run bash "$GATE" check github.com
  [ "$status" -eq 1 ]
  printf 'domains:\n  - domain: github.com\n    protocols: [https]\n  - 5\n' > "$EGRESS_ALLOWLIST"
  run bash "$GATE" check github.com
  [ "$status" -eq 1 ]
}

@test "aud3 P2: status informa política ilegible, no éxito con cero dominios" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains: [\n' > "$EGRESS_ALLOWLIST"
  run bash "$GATE" status
  [ "$status" -ne 0 ]
}

# ── P2: el registro de denegaciones es JSON válido ────────────────────────────

@test "aud3 P2: un agente con comillas produce un registro JSON válido" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains: []\n' > "$EGRESS_ALLOWLIST"
  SAVIA_ACTIVE_AGENT='ag"ente\x' run bash "$GATE" check evil.example.com
  [ "$status" -eq 1 ]
  tail -1 "$PROJECT_ROOT/output/egress-denials.jsonl" | python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["agent"]=="ag\"ente\\x"'
}

@test "aud3 P2: si no se puede escribir el registro se avisa y se conserva la denegación" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains: []\n' > "$EGRESS_ALLOWLIST"
  mkdir "$PROJECT_ROOT/output/egress-denials.jsonl"
  run bash "$GATE" check evil.example.com
  [ "$status" -eq 1 ]
  [[ "$output" == *"registro"* ]]
}

# ── P2: propuestas sin enlaces activos ni credenciales ────────────────────────

@test "aud3 P2: propose neutraliza URLs y redacta credenciales en Markdown y stdout" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains: []\n' > "$EGRESS_ALLOWLIST"
  local tok="gh""p_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  run bash "$GATE" propose docs.example.com "ver https://ejemplo.invalid/x?t=1 clave $tok"
  [ "$status" -eq 0 ]
  [[ "$output" != *"https://ejemplo.invalid"* ]]
  [[ "$output" != *"ABCDEFGHIJ"* ]]
  ! grep -q "https://ejemplo.invalid" "$PROJECT_ROOT/output/egress-proposals.md"
  ! grep -q "ABCDEFGHIJ" "$PROJECT_ROOT/output/egress-proposals.md"
}

@test "aud3 P2: propose con dominio inválido no lo copia" {
  export EGRESS_ALLOWLIST="$BATS_TEST_TMPDIR/p.yaml"
  printf 'domains: []\n' > "$EGRESS_ALLOWLIST"
  run bash "$GATE" propose '`x`](http://evil.invalid)' "motivo"
  [ "$status" -ne 0 ]
  [ ! -s "$PROJECT_ROOT/output/egress-proposals.md" ]
}
