#!/usr/bin/env bats
# SE-466 S3/S4 (AC5) — la CI de dependencias bloquea de verdad: sin `|| true` ni
# continue-on-error, con el gate OSV y su línea base, acciones por SHA y permisos mínimos.
# Acotado al job dependency-audit de ci.yml y a dependency-audit.yml.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
CI="$ROOT/.github/workflows/ci.yml"
DA="$ROOT/.github/workflows/dependency-audit.yml"
GATE='osv-lockfile-audit.py --fail-on high --baseline docs/security/osv-baseline.json'

# Imprime el bloque del job $2 (clave a 2 espacios bajo jobs:) del workflow $1.
job_block() {
  awk -v job="  $2:" '
    $0 == job { on = 1; print; next }
    on && /^  [A-Za-z0-9_-]+:[[:space:]]*$/ { exit }
    on { print }' "$1"
}

@test "AC5: el job dependency-audit de ci.yml existe" {
  run job_block "$CI" dependency-audit
  [ -n "$output" ]
}

@test "AC5: el job dependency-audit de ci.yml no lleva || true ni continue-on-error" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit | grep -nE '\|\|[[:space:]]*true|continue-on-error'"
  [ "$status" -ne 0 ]
}

@test "AC5: dependency-audit.yml no lleva || true ni continue-on-error" {
  run grep -nE '\|\|[[:space:]]*true|continue-on-error' "$DA"
  [ "$status" -ne 0 ]
}

@test "S3: el job dependency-audit de ci.yml ejecuta el gate OSV con la línea base" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"$GATE"* ]]
}

@test "S4: dependency-audit.yml ejecuta el gate OSV con la línea base" {
  run grep -F "$GATE" "$DA"
  [ "$status" -eq 0 ]
}

@test "S4: dependency-audit.yml ya no audita objetivos inexistentes" {
  run grep -nE 'scripts/requirements\.txt|\.opencode/package\.json|pip-audit -r' "$DA"
  [ "$status" -ne 0 ]
}

@test "permisos mínimos: dependency-audit.yml solo lee contenido" {
  run grep -nE '^[[:space:]]*(contents|actions|checks|issues|pull-requests|packages|id-token|security-events|statuses|deployments|pages):[[:space:]]*write' "$DA"
  [ "$status" -ne 0 ]
  run grep -nE '^permissions:[[:space:]]*$' "$DA"
  [ "$status" -eq 0 ]
  run grep -nE '^[[:space:]]+contents:[[:space:]]*read' "$DA"
  [ "$status" -eq 0 ]
}

@test "permisos mínimos: el job de ci.yml declara contents: read y nada de write" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"contents: read"* ]]
  [[ "$output" != *": write"* ]]
}

@test "checkout sin credenciales persistidas en ambos" {
  run bash -c "$(declare -f job_block); job_block '$CI' dependency-audit"
  [[ "$output" == *"persist-credentials: false"* ]]
  run grep -F "persist-credentials: false" "$DA"
  [ "$status" -eq 0 ]
}

@test "acciones fijadas por SHA de 40 hex en ambos" {
  run bash -c "{ $(declare -f job_block); job_block '$CI' dependency-audit; cat '$DA'; } \
    | grep -E '^[[:space:]]*-?[[:space:]]*uses:' \
    | grep -vE 'uses:[[:space:]]*[^[:space:]#]+@[0-9a-f]{40}([[:space:]]|$)'"
  [ "$status" -ne 0 ]
}

@test "caso negativo: el BATS detecta || true en un job de fixture" {
  tmp="$BATS_TEST_TMPDIR/ci.yml"
  printf 'jobs:\n  dependency-audit:\n    steps:\n      - run: npm audit || true\n  otro:\n    steps: []\n' > "$tmp"
  run bash -c "$(declare -f job_block); job_block '$tmp' dependency-audit | grep -nE '\|\|[[:space:]]*true|continue-on-error'"
  [ "$status" -eq 0 ]
}

@test "la línea base versionada existe y es JSON con lista de excepciones" {
  run python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d["exceptions"], list)' \
    "$ROOT/docs/security/osv-baseline.json"
  [ "$status" -eq 0 ]
}

# --- AC3/AC4 por CLI (solo stdlib: la CI ejecuta BATS, no los .py de pytest) ---
gate_fixture() {
  G="$BATS_TEST_TMPDIR/g"; mkdir -p "$G"
  printf 'pillow==9.0.0\n' > "$G/requirements.txt"
  printf '{"batch":{"results":[{"vulns":[{"id":"%s"}]}]},"vulns":{"%s":{"id":"%s","aliases":[]%s}}}' \
    "$1" "$1" "$1" "$2" > "$G/off.json"
  printf '{"version":1,"exceptions":[%s]}' "$3" > "$G/base.json"
}
run_gate() {
  python3 -I "$ROOT/scripts/osv-lockfile-audit.py" --root "$G" --lockfile requirements.txt \
    --offline "$G/off.json" --fail-on high --baseline "$G/base.json" --today 2026-11-28
}
HIGH_SEV=',"severity":[{"type":"CVSS_V3","score":"CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:N/A:N"}]'

@test "AC3 CLI: aviso alto fuera de la línea base sale 1 y lo nombra" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" ""
  run run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"BLOQUEA GHSA-aaaa-bbbb-cccc"* ]]
}

@test "AC3 CLI: el mismo aviso con excepción vigente sale 0" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","motivo":"no alcanzable: test","caduca":"2027-01-31"}'
  run run_gate
  [ "$status" -eq 0 ]
}

@test "AC3 CLI: aviso sin severidad fuera de la línea base sale 1" {
  gate_fixture RUSTSEC-2024-0001 "" ""
  run run_gate
  [ "$status" -eq 1 ]
}

@test "excepción caducada vuelve a bloquear (CLI)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","motivo":"no alcanzable","caduca":"2026-11-27"}'
  run run_gate
  [ "$status" -eq 1 ]
  [[ "$output" == *"CADUCADA"* ]]
}

@test "AC4 CLI: excepción sin motivo falla cerrado (2)" {
  gate_fixture GHSA-aaaa-bbbb-cccc "$HIGH_SEV" '{"id":"GHSA-aaaa-bbbb-cccc","caduca":"2027-01-31"}'
  run run_gate
  [ "$status" -eq 2 ]
  [[ "$output" == *"falla cerrado"* ]]
}
