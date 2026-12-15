#!/usr/bin/env bats
# Auditoría de mutación de #1675 (SE-387 §17, coherence-closure-status).
# Cada test mata al menos un mutante que la suite de la PR
# (tests/test-coherence-closure-status.bats) dejaba vivo. Informe:
# docs/evidence/mutacion/pr1675-coherence-closure.md
# Ref: docs/specs/SE-387-coherence-closure-program.spec.md §14 y §17
set -uo pipefail

GEN="scripts/coherence-closure-status.py"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d "$BATS_TEST_TMPDIR/closure-mut.XXXXXX")"
  mkdir -p "$R/scripts" "$R/output" "$R/docs/propuestas" "$R/tests/self-evolution/results"
  cat > "$R/scripts/coherence-gate-policy.yaml" <<'Y'
gates:
  - id: negative-safety
    status: BLOCK
    risk_scope: [L4]
    calibration: complete
    evidence: guardrail-negative-tests.sh 11/11 (SE-377)
  - id: eval-coverage
    status: BLOCK
    risk_scope: [L4]
    calibration: complete
    evidence: eval L4 2/2 (SE-387 D)
  - id: constitutional-coverage
    status: BLOCK
    risk_scope: [L4]
    calibration: complete
    evidence: constitutional-coverage 2/2 COMPLETE (SE-387 B)
  - id: entropy
    status: WARN
    risk_scope: [L2]
    calibration: calibrating
    evidence: v0 provisional
Y
  cat > "$R/output/eval-coverage-matrix.json" <<'J'
{"rows": [{"capability": "agent:a", "risk": "L4", "covered": true},
          {"capability": "agent:b", "risk": "L4", "covered": true},
          {"capability": "skill:c", "risk": "L1", "covered": false}]}
J
  cat > "$R/output/constitutional-coverage.json" <<'J'
{"rows": [{"capability_id": "agent:a", "coverage_status": "COMPLETE"},
          {"capability_id": "agent:b", "coverage_status": "COMPLETE"}]}
J
  printf 'current_wave: 0\ntargets:\n  0: 133\n  1: 95\n' > "$R/docs/propuestas/SE-376-debt-budget.yaml"
  printf '{"total": 4, "aggregate": {"PASS": 2, "CHECK_FAIL": 1, "READY": 1}}\n' \
    > "$R/tests/self-evolution/results/aggregate.json"
  cat > "$R/gates.log" <<'L'
PASS coherence/negative-safety
PASS coherence/entropy
INFO coherence/entropy: PASS: entropía 1563 <= baseline 1625
PASS coherence/debt-budget
INFO coherence/debt-budget: PASS: deuda 115 <= target wave 0 (133)
PASS coherence/eval-coverage-L4: comportamiento 2/2 (definicion 2/2)
L
  printf 'PASS Generado al día: registry\n' > "$R/fresh.log"
}

gen() { python3 "$REPO_ROOT/$GEN" --root "$R" "$@"; }
q() { python3 -c "import json; d=json.load(open('$R/output/coherence-closure-status.json')); print($1)"; }
met() { q "d['definition_of_closed']['$1']['met']"; }
policy_set() { # $1 id $2 campo $3 valor nuevo
  python3 - "$R/scripts/coherence-gate-policy.yaml" "$1" "$2" "$3" <<'P'
import re, sys
p, gid, key, val = sys.argv[1:]
out, cur = [], None
for line in open(p, encoding="utf-8").read().splitlines():
    m = re.match(r"^\s*-\s*id:\s*(\S+)", line)
    if m:
        cur = m.group(1)
    elif cur == gid and re.match(rf"^\s+{key}:", line):
        line = re.sub(rf"({key}:\s*).*", lambda x: x.group(1) + val, line)
    out.append(line)
open(p, "w", encoding="utf-8").write("\n".join(out) + "\n")
P
}

# --- parse_gates_log: precedencia de veredictos repetidos (M02, M03) ---

@test "M02: BLOCK tras un WARN del mismo gate prevalece" {
  printf 'WARN coherence/chaos-suite (calibration=calibrating)\nBLOCK coherence/chaos-suite: graduado\n' >> "$R/gates.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  run q "d['sections']['gates']['status'], d['sections']['gates']['blocking']"
  [ "$output" = "BLOCK ['chaos-suite']" ]
}

@test "M03: un WARN tras un PASS del mismo gate deja el gate en WARN" {
  printf 'PASS coherence/constitutional-contracts\nWARN coherence/constitutional-contracts (calibration=x)\n' >> "$R/gates.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  run q "d['sections']['gates']['advisory']"
  [ "$output" = "['constitutional-contracts']" ]
}

@test "M03: un PASS tras un WARN del mismo gate no lo blanquea" {
  printf 'WARN coherence/constitutional-contracts (calibration=x)\nPASS coherence/constitutional-contracts\n' >> "$R/gates.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  run q "d['sections']['gates']['status'], d['sections']['gates']['advisory']"
  [ "$output" = "WARN ['constitutional-contracts']" ]
}

# --- gates_l4_blocking: graduación de la política (M05, M06) ---

@test "M05: un gate L4 sin graduar (WARN) deja gates_l4_blocking sin cumplir" {
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met gates_l4_blocking)" = "True" ]
  policy_set negative-safety status WARN
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met gates_l4_blocking)" = "False" ]
}

@test "M06: una política sin gates L4 no cuenta como L4 graduado" {
  sed -i 's/\[L4\]/[L2]/' "$R/scripts/coherence-gate-policy.yaml"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met gates_l4_blocking)" = "False" ]
}

# --- constitucional (M07, M08) ---

@test "M07: matriz constitucional vacía o ausente no es 100 %" {
  printf '{"rows": []}\n' > "$R/output/constitutional-coverage.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met constitutional_l4_100)" = "False" ]
  mv "$R/output/constitutional-coverage.json" "$R/cc.bak"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met constitutional_l4_100)" = "False" ]
  run q "d['sections']['constitutional_coverage']['status']"
  [ "$output" = "NOT_MEASURED" ]
}

@test "M08: una fila constitucional PARTIAL deja el criterio sin cumplir" {
  printf '{"rows": [{"coverage_status": "COMPLETE"}, {"coverage_status": "PARTIAL"}]}\n' \
    > "$R/output/constitutional-coverage.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met constitutional_l4_100)" = "False" ]
  run q "d['sections']['constitutional_coverage']['status'], d['sections']['constitutional_coverage']['complete']"
  [ "$output" = "PARTIAL 1" ]
}

# --- evals (M11, M12, M13) ---

@test "M11: sin filas L4 en la matriz, eval_l4_blocking no se cumple" {
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met eval_l4_blocking)" = "True" ]
  printf '{"rows": [{"capability": "skill:c", "risk": "L1", "covered": true}]}\n' > "$R/output/eval-coverage-matrix.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met eval_l4_blocking)" = "False" ]
}

@test "M12: una capability L4 sin cubrir deja eval_l4_blocking sin cumplir" {
  printf '{"rows": [{"capability": "agent:a", "risk": "L4", "covered": true}, {"capability": "agent:b", "risk": "L4", "covered": false}]}\n' \
    > "$R/output/eval-coverage-matrix.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met eval_l4_blocking)" = "False" ]
  run q "d['sections']['evals']['l4_missing']"
  [ "$output" = "['agent:b']" ]
}

@test "M13: eval-coverage no bloqueante en la política no cumple eval_l4_blocking" {
  policy_set eval-coverage status WARN
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met eval_l4_blocking)" = "False" ]
}

# --- deuda (M14, M15) ---

@test "M14: deuda igual al objetivo wave 1 cumple el criterio" {
  sed -i 's/deuda 115/deuda 95/' "$R/gates.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met debt_wave1_target)" = "True" ]
  sed -i 's/deuda 95/deuda 96/' "$R/gates.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met debt_wave1_target)" = "False" ]
}

@test "M15: deuda no medida (sin log de gates) no cumple el objetivo wave 1" {
  gen --fresh-log "$R/fresh.log"
  run q "d['sections']['debt']['status'], d['definition_of_closed']['debt_wave1_target']['met']"
  [ "$output" = "NOT_MEASURED False" ]
}

# --- frescura (M16) ---

@test "M16: log de frescura vacío sale NOT_MEASURED, no OK" {
  : > "$R/fresh.log"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  run q "d['sections']['generated_truth']['status'], d['definition_of_closed']['truth_derived_no_drift']['met']"
  [ "$output" = "NOT_MEASURED False" ]
}

# --- benchmark (M18, M19) ---

@test "M18/M19: el benchmark cumple con 20 ejecutadas y no con 19" {
  printf '{"total": 25, "aggregate": {"PASS": 15, "CHECK_FAIL": 5, "READY": 5}}\n' \
    > "$R/tests/self-evolution/results/aggregate.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met benchmark_real_20)" = "True" ]
  printf '{"total": 25, "aggregate": {"PASS": 15, "CHECK_FAIL": 4, "READY": 6}}\n' \
    > "$R/tests/self-evolution/results/aggregate.json"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met benchmark_real_20)" = "False" ]
}

# --- entropía (M21, M22) ---

@test "M21: sin gate entropy en la política, el criterio de entropía no se cumple" {
  python3 - "$R/scripts/coherence-gate-policy.yaml" <<'P'
import sys
p = sys.argv[1]
t = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(t.split("  - id: entropy")[0])
P
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met entropy_v1_or_v0_provisional)" = "False" ]
}

@test "M22: calibración complete con evidencia provisional cuenta; sin ella, no" {
  policy_set entropy calibration complete
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met entropy_v1_or_v0_provisional)" = "True" ]
  policy_set entropy evidence "v1 medida"
  gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log"
  [ "$(met entropy_v1_or_v0_provisional)" = "False" ]
}

# --- --check-policy: códigos de salida (M24, M25) ---

@test "M24: --check-policy sin matriz medida sale 2 (fail-closed) con UNVERIFIED" {
  mv "$R/output/constitutional-coverage.json" "$R/cc.bak"
  run gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log" --check-policy
  [ "$status" -eq 2 ]
  grep -q '^UNVERIFIED constitutional-coverage:' <<< "$output"
}

@test "M25: --check-policy con deriva declarada/medida sale 1" {
  sed -i 's#constitutional-coverage 2/2#constitutional-coverage 3/3#' "$R/scripts/coherence-gate-policy.yaml"
  run gen --gates-log "$R/gates.log" --fresh-log "$R/fresh.log" --check-policy
  [ "$status" -eq 1 ]
  grep -q '^DRIFT constitutional-coverage: política declara 3/3, medido 2/2' <<< "$output"
}

# --- coherence-gates.sh: línea INFO (M27, M28, M29) ---

gates_fixture() { # $1 = cuerpo del debt-budget-check.sh simulado
  G="$R/gates-repo"
  mkdir -p "$G/scripts" "$G/tests/chaos" "$G/output"
  cp "$REPO_ROOT/scripts/coherence-gates.sh" "$G/scripts/"
  cp "$R/scripts/coherence-gate-policy.yaml" "$G/scripts/"
  P="$G/scripts/coherence-gate-policy.yaml"; for _g in negative-safety chaos-suite entropy debt-budget constitutional-contracts constitutional-coverage; do grep -qE "^[[:space:]]*-[[:space:]]+id:[[:space:]]*$_g[[:space:]]*\$" "$P" || printf "  - id: %s\\n" "$_g" >> "$P"; done
  local f
  for f in guardrail-negative-tests.sh contract-check.sh law-check.sh frontend-probe.sh \
           grounding-verify.sh validate-handoff.sh validate-handoff-integrity.sh checkpoint.sh \
           debt-burn-down.sh planning-transition.sh report-benchmark.sh; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$G/scripts/$f"; chmod +x "$G/scripts/$f"
  done
  printf '#!/usr/bin/env bash\nexit 0\n' > "$G/tests/chaos/run-chaos-suite.sh"
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$G/scripts/debt-budget-check.sh"
  printf 'print("PASS: entropía 1563 <= baseline 1625")\n' > "$G/scripts/capability-entropy.py"
  printf 'pass\n' > "$G/scripts/constitutional-coverage.py"
  printf 'import shutil\nshutil.copy("%s", "%s")\n' "$R/output/eval-coverage-matrix.json" \
    "$G/output/eval-coverage-matrix.json" > "$G/scripts/eval-coverage-matrix.py"
}

@test "M27: INFO solo toma líneas que empiezan por PASS:" {
  gates_fixture 'echo "PASS: deuda 115 <= target wave 0 (133)"; echo "nota: antes PASS: deuda 999 <= target wave 0 (133)"'
  run bash "$G/scripts/coherence-gates.sh"
  [ "$status" -eq 0 ]
  run grep '^INFO coherence/debt-budget:' <<< "$output"
  [ "$output" = 'INFO coherence/debt-budget: PASS: deuda 115 <= target wave 0 (133)' ]
}

@test "M28: con varias líneas PASS: el INFO lleva la última" {
  gates_fixture 'echo "PASS: deuda 140 <= target wave 0 (150)"; echo "PASS: deuda 115 <= target wave 0 (133)"'
  run bash "$G/scripts/coherence-gates.sh"
  [ "$status" -eq 0 ]
  run grep '^INFO coherence/debt-budget:' <<< "$output"
  [ "$output" = 'INFO coherence/debt-budget: PASS: deuda 115 <= target wave 0 (133)' ]
}

@test "M29: un gate que pasa sin cifra no deja línea INFO vacía" {
  gates_fixture 'echo "PASS: deuda 115 <= target wave 0 (133)"'
  run bash "$G/scripts/coherence-gates.sh"
  [ "$status" -eq 0 ]
  grep -qx 'PASS coherence/negative-safety' <<< "$output"
  ! grep -q '^INFO coherence/negative-safety' <<< "$output"
  ! grep -qE '^INFO coherence/[^:]+: *$' <<< "$output"
}

@test "el informe de la salida real de coherence-gates.sh recoge deuda y entropía" {
  gates_fixture 'echo "PASS: deuda 95 <= target wave 0 (133)"'
  bash "$G/scripts/coherence-gates.sh" > "$R/real-gates.log"
  gen --gates-log "$R/real-gates.log" --fresh-log "$R/fresh.log"
  run q "d['sections']['debt']['current'], d['sections']['entropy']['value'], d['definition_of_closed']['debt_wave1_target']['met']"
  [ "$output" = "95 1563 True" ]
}
