#!/usr/bin/env bats
# test-gates-varios-argv.bats — lección L2 (dato dentro del programa Python) y L10
# (fallo abierto) en cuatro gates: pre-push-security-gate, rule-manifest-integrity,
# ci-test-quality-gate y fix-survival-check.
#
# Cada gate se copia a un árbol propio cuya ruta lleva una comilla y una carga
# que, interpolada en `python3 -c "…'$X'…"`, ejecuta `touch centinela`. El gate
# debe dar el mismo veredicto que con una ruta normal y no crear el centinela.
# Los umbrales y contadores no numéricos fallan cerrados.

HOSTILE="h'+__import__('os').system('touch centinela')+'\$(touch centinela)"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WORK="$BATS_TEST_TMPDIR/cwd"
  mkdir -p "$WORK"
  cd "$WORK"
}

no_centinela() {
  [ ! -e "$WORK/centinela" ]
  [ ! -e "$WORK/scripts/centinela" ]
}

# ── rule-manifest-integrity.sh ──────────────────────────────────────────────
rmi_tree() {  # rmi_tree <raíz>
  local r="$1"
  mkdir -p "$r/scripts" "$r/docs/rules/domain"
  cp "$REPO/scripts/rule-manifest-integrity.sh" "$r/scripts/"
  printf '# índice\n' > "$r/docs/rules/domain/INDEX.md"
  printf '# a\n' > "$r/docs/rules/domain/a.md"
  printf '{"rules": {"a.md": {"tier": 1}}}\n' > "$r/docs/rules/domain/rule-manifest.json"
}

@test "rule-manifest-integrity: ruta normal da PASS (control)" {
  rmi_tree "$BATS_TEST_TMPDIR/normal"
  run bash "$BATS_TEST_TMPDIR/normal/scripts/rule-manifest-integrity.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Manifest entries:    1"* ]]
  [[ "$output" == *"VERDICT: PASS"* ]]
}

@test "rule-manifest-integrity: ruta hostil no ejecuta nada y da el mismo PASS" {
  local r="$BATS_TEST_TMPDIR/$HOSTILE"
  rmi_tree "$r"
  run bash "$r/scripts/rule-manifest-integrity.sh"
  no_centinela
  [ "$status" -eq 0 ]
  [[ "$output" == *"Manifest entries:    1"* ]]
  [[ "$output" == *"VERDICT: PASS"* ]]
}

@test "rule-manifest-integrity: JSON roto en ruta hostil sigue en FAIL (negativo)" {
  local r="$BATS_TEST_TMPDIR/$HOSTILE"
  rmi_tree "$r"
  printf '{roto' > "$r/docs/rules/domain/rule-manifest.json"
  run bash "$r/scripts/rule-manifest-integrity.sh"
  no_centinela
  [ "$status" -eq 1 ]
  [[ "$output" == *"not valid JSON"* ]]
}

# ── pre-push-security-gate.sh ───────────────────────────────────────────────
pp_tree() {  # pp_tree <raíz>; gitleaks simulado con un hallazgo
  local r="$1"
  mkdir -p "$r/scripts" "$r/.claude/hooks/lib" "$BATS_TEST_TMPDIR/bin"
  cp "$REPO/scripts/pre-push-security-gate.sh" "$r/scripts/"
  cp "$REPO/.claude/hooks/lib/gate-result.sh" "$r/.claude/hooks/lib/"
  printf 'output/\n' > "$r/.gitignore"
  cat > "$BATS_TEST_TMPDIR/bin/gitleaks" <<'SH'
#!/usr/bin/env bash
out=""
while [[ $# -gt 0 ]]; do
  [[ "$1" == "--report-path" ]] && out="$2"
  shift
done
printf '[{"RuleID":"regla-x","File":"f.txt","StartLine":3}]' > "$out"
exit 1
SH
  chmod +x "$BATS_TEST_TMPDIR/bin/gitleaks"
}
pp_run() {  # pp_run <raíz> [env...]
  local r="$1"; shift
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$@" bash "$r/scripts/pre-push-security-gate.sh" \
    <<< "refs/heads/x 1111111111111111111111111111111111111111 refs/heads/x 0000000000000000000000000000000000000000"
}

@test "pre-push: ruta normal bloquea y registra el hallazgo con scan_ts (control)" {
  local r="$BATS_TEST_TMPDIR/normal"
  pp_tree "$r"
  pp_run "$r"
  [ "$status" -eq 1 ]
  [ "$(wc -l < "$r/output/security/pre-push-findings.jsonl")" -eq 1 ]
  grep -q '"RuleID": "regla-x"' "$r/output/security/pre-push-findings.jsonl"
  grep -q '"scan_ts": "' "$r/output/security/pre-push-findings.jsonl"
}

@test "pre-push: ruta hostil no ejecuta nada, bloquea y registra igual" {
  local r="$BATS_TEST_TMPDIR/$HOSTILE"
  pp_tree "$r"
  pp_run "$r"
  no_centinela
  [ "$status" -eq 1 ]
  [ "$(wc -l < "$r/output/security/pre-push-findings.jsonl")" -eq 1 ]
  grep -q '"RuleID": "regla-x"' "$r/output/security/pre-push-findings.jsonl"
}

@test "pre-push: una fecha hostil queda como texto en scan_ts" {
  local r="$BATS_TEST_TMPDIR/normal"
  pp_tree "$r"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s"\n' "x'+__import__('os').system('touch centinela')+'" > "$BATS_TEST_TMPDIR/bin/date"
  chmod +x "$BATS_TEST_TMPDIR/bin/date"
  pp_run "$r"
  no_centinela
  [ "$status" -eq 1 ]
  python3 - "$r/output/security/pre-push-findings.jsonl" <<'PY'
import json, sys
item = json.loads(open(sys.argv[1]).readline())
assert item["scan_ts"].startswith("x'+__import__"), item["scan_ts"]
PY
}

# ── ci-test-quality-gate.sh ─────────────────────────────────────────────────
gate_fx() {  # gate_fx <json del auditor simulado>
  G="$BATS_TEST_TMPDIR/g"; mkdir -p "$G/scripts" "$G/tests"
  cp "$REPO/scripts/ci-test-quality-gate.sh" "$REPO/scripts/test-auditor-engine.py" \
     "$REPO/scripts/quality-gate-adaptive.py" "$G/scripts/"
  printf '%s\n' "$1" > "$G/audit.out"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$G/audit.out" > "$G/scripts/test-auditor.sh"
  printf '#!/usr/bin/env bash\necho "{\\"coverage_percent\\": 91}"\n' > "$G/scripts/test-coverage-checker.sh"
  printf '#!/usr/bin/env bats\n@test "x" {\n  [ 1 -eq 1 ]\n}\n' > "$G/tests/ok.bats"
  echo 0 > "$G/base.count"; : > "$G/base.findings"
}
gate_run() {
  run env SAVIA_VACUITY_ROOT="$G" SAVIA_VACUITY_BASELINE="$G/base.count" "$@" bash "$G/scripts/ci-test-quality-gate.sh"
}

@test "quality-gate: umbral '0 or 1' no cambia el veredicto (negativo)" {
  gate_fx '{"total_files":1,"results":[{"file":"a.bats","total":10}]}'
  gate_run "SAVIA_QUALITY_GATE_FIXED_MIN=0 or 1"
  [[ "$output" != *"RESULT: PASS"* ]]
}

@test "quality-gate: umbral con __import__ no ejecuta nada (negativo)" {
  gate_fx '{"total_files":1,"results":[{"file":"a.bats","total":10}]}'
  gate_run "SAVIA_QUALITY_GATE_FIXED_MIN=__import__('os').system('touch centinela')"
  no_centinela
  [[ "$output" != *"RESULT: PASS"* ]]
}

@test "quality-gate: puntuación no numérica no se lee como aprobada (negativo)" {
  gate_fx '{"total_files":2,"results":[{"file":"a.bats","total":"x"},{"file":"b.bats","total":95}]}'
  gate_run
  [[ "$output" != *"RESULT: PASS"* ]]
  [[ "$output" == *"RESULT: WARN — calidad sin medir"* ]]
}

@test "quality-gate: puntuación null no se lee como aprobada (negativo)" {
  gate_fx '{"total_files":1,"results":[{"file":"a.bats","total":null}]}'
  gate_run
  [[ "$output" != *"RESULT: PASS"* ]]
}

@test "quality-gate: umbral decimal válido sigue filtrando (control)" {
  gate_fx '{"total_files":2,"results":[{"file":"a.bats","total":79},{"file":"b.bats","total":80}]}'
  gate_run SAVIA_QUALITY_GATE_FIXED_MIN=79.5
  [[ "$output" == *"Audited: 2 files, 1 below threshold (79.5)"* ]]
  [[ "$output" == *"a.bats: 79/100 (threshold 79.5)"* ]]
  [[ "$output" == *"RESULT: WARN — tests below quality threshold (79.5)"* ]]
}

@test "quality-gate: todos por encima da PASS (control)" {
  gate_fx '{"total_files":2,"results":[{"file":"a.bats","total":80},{"file":"b.bats","total":95}]}'
  gate_run
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESULT: PASS"* ]]
}

# ── fix-survival-check.sh ───────────────────────────────────────────────────
@test "fix-survival: --days con código no ejecuta nada y sale con error" {
  run env CLAUDE_PROJECT_DIR="$REPO" bash "$REPO/scripts/fix-survival-check.sh" --json \
    --days "__import__('os').system('touch centinela')"
  no_centinela
  [ "$status" -ne 0 ]
  [[ "$output" != *'"survival_rate"'* ]]
}

@test "fix-survival: --days no entero falla cerrado (negativo)" {
  run env CLAUDE_PROJECT_DIR="$REPO" bash "$REPO/scripts/fix-survival-check.sh" --json --days "7 or 1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ERROR"* ]]
  run env CLAUDE_PROJECT_DIR="$REPO" bash "$REPO/scripts/fix-survival-check.sh" --json --days "-3"
  [ "$status" -ne 0 ]
}

@test "fix-survival: --days 7 da JSON válido con tasa en [0,1] (control)" {
  run env CLAUDE_PROJECT_DIR="$REPO" bash "$REPO/scripts/fix-survival-check.sh" --json --days 7 --branch HEAD
  [ "$status" -eq 0 ]
  python3 -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["days_back"] == 7
assert 0 <= d["survival_rate"] <= 1
assert d["fixes_survived"] <= d["fixes_total"]
' "$output"
}
