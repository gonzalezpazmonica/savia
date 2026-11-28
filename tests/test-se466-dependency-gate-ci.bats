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
