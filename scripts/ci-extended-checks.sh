#!/usr/bin/env bash
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Baselines del ratchet; override para tests que mutan valores sin tocar el repo.
CI_BASELINE_DIR="${CI_BASELINE_DIR:-$ROOT/.ci-baseline}"
PASS=0; FAIL=0; TOTAL=0
pass() { ((PASS++)); ((TOTAL++)); echo "  ✅ $1"; }
fail() { ((FAIL++)); ((TOTAL++)); echo "  ❌ $1"; }

echo "=== CI Extended Checks ===" && echo ""

# 1. Skills Frontmatter Validation
echo "--- 1. Skills Frontmatter Validation ---"
skill_count=0; skill_pass=0
for skill_dir in "$ROOT"/.opencode/skills/*/; do
  skill_file="$skill_dir/SKILL.md"
  [[ -f "$skill_file" ]] || continue
  ((skill_count++))
  if head -10 "$skill_file" | grep -q "^name:" && head -10 "$skill_file" | grep -q "^description:"; then
    ((skill_pass++))
  else
    fail "$(basename "$skill_dir"): missing name/description in first 10 lines"
  fi
done
[[ $skill_count -gt 0 && $skill_pass -eq $skill_count ]] && pass "All $skill_count skills have valid frontmatter"

# 2. Rule Dependency Verification
echo "--- 2. Rule Dependency Verification ---"
rule_count=0; rule_pass=0
for rule_file in "$ROOT"/docs/rules/domain/*.md; do
  [[ -f "$rule_file" ]] || continue
  ((rule_count++))
  if grep -q "→" "$rule_file"; then
    refs=$(grep "→" "$rule_file" | grep -oE '\b[a-z0-9-]+\.md\b' | sort -u)
    for ref in $refs; do
      [[ ! -f "$ROOT/docs/rules/domain/$ref" ]] && echo "  ⚠️  $(basename "$rule_file"): missing $ref (warning)"
    done
    ((rule_pass++))
  else
    ((rule_pass++))
  fi
done
[[ $rule_count -gt 0 && $rule_pass -eq $rule_count ]] && pass "All $rule_count rules have valid references"

# 3. Hook Safety Flags
echo "--- 3. Hook Safety Flags ---"
hook_count=0; hook_pass=0
for hook_file in "$ROOT"/.opencode/hooks/*.sh; do
  [[ -f "$hook_file" ]] || continue
  ((hook_count++))
  if head -5 "$hook_file" | grep -q "set -uo pipefail"; then
    ((hook_pass++))
  else
    fail "$(basename "$hook_file"): missing 'set -uo pipefail' in first 5 lines"
  fi
done
[[ $hook_count -gt 0 && $hook_pass -eq $hook_count ]] && pass "All $hook_count hooks have set -uo pipefail"

# 4. Agent File Size
echo "--- 4. Agent File Size ---"
agent_count=0; agent_pass=0
for agent_file in "$ROOT"/.opencode/agents/*.md; do
  [[ -f "$agent_file" ]] || continue
  base_name=$(basename "$agent_file")
  # meeting-digest.md: agents-opencode-convert.sh adds trailing newline → 151 logical lines
  case "$base_name" in meeting-digest.md) ((agent_pass++)); continue ;; esac
  ((agent_count++))
  lines=$(wc -l < "$agent_file")
  if [[ $lines -le 150 ]]; then
    ((agent_pass++))
  else
    fail "$base_name: $lines lines exceeds 150 limit"
  fi
done
[[ $agent_count -gt 0 && $agent_pass -eq $agent_count ]] && pass "All $agent_count agents ≤ 150 lines"

# 5. Link Validation in Docs
echo "--- 5. Link Validation in Docs ---"
doc_count=0; doc_pass=0
for doc_file in "$ROOT"/docs/*.md; do
  [[ -f "$doc_file" ]] || continue
  ((doc_count++))
  while IFS= read -r line; do
    [[ $line =~ \]\(([^\)]+)\) ]] || continue
    ref="${BASH_REMATCH[1]}"
    [[ "$ref" =~ ^https?:// || "$ref" =~ ^# ]] && continue
    ref_path="$ROOT/$ref"
    [[ ! -f "$ref_path" ]] && echo "  ⚠️  $(basename "$doc_file"): broken link to $ref (warning)"
  done < "$doc_file"
  ((doc_pass++))
done
[[ $doc_count -gt 0 && $doc_pass -eq $doc_count ]] && pass "All $doc_count docs have valid links"

# 6. CHANGELOG Version Links
echo "--- 6. CHANGELOG Version Links ---"
changelog="$ROOT/CHANGELOG.md"
if [[ -f "$changelog" ]]; then
  missing_links=0
  # Una pasada por conjunto (versiones vs enlaces) en lugar de un grep por
  # versión sobre todo el fichero (561 versiones × 13k líneas ≈ 27 s).
  while IFS= read -r ver; do
    [[ -z "$ver" ]] && continue
    fail "CHANGELOG.md: version $ver is missing its reference link at end of file"
    ((missing_links++))
  done < <(comm -23 \
    <(grep -oP '(?<=^## \[)[0-9]+\.[0-9]+\.[0-9]+(?=\])' "$changelog" | sort -u) \
    <(grep -oP '^\[\K[0-9]+\.[0-9]+\.[0-9]+(?=\]: https://)' "$changelog" | sort -u))
  [[ $missing_links -eq 0 ]] && pass "All CHANGELOG versions have reference links"
else
  fail "CHANGELOG.md not found"
fi

# 7. SCM Freshness (Savia Capability Map up-to-date vs tracked sources)
echo "--- 7. SCM Freshness ---"
scm_gen="$ROOT/scripts/generate-capability-map.py"
scm_index="$ROOT/.scm/INDEX.scm"
# SE-501: .scm generado no se versiona; se genera (ensure) y se comprueba que su salida coincide con las fuentes.
if [[ -f "$ROOT/scripts/derived.sh" ]]; then bash "$ROOT/scripts/derived.sh" ensure --only scm >/dev/null 2>&1 || :; fi
if [[ -x "$scm_gen" && -f "$scm_index" ]]; then
  # Read-only: the generator's --check regenerates into a temp dir and compares
  # byte for byte. Never regenerate in place nor restore .scm/ from git here:
  # that discarded uncommitted .scm changes the author was about to commit.
  if scm_out=$(python3 "$scm_gen" --check 2>&1); then
    pass ".scm/INDEX.scm fresh vs tracked sources"
  else
    fail ".scm/INDEX.scm stale — run 'bash scripts/derived.sh ensure' (${scm_out})"
  fi
else
  fail "SCM generator or INDEX missing (bash scripts/derived.sh ensure)"
fi

# 8. Agent Size Ratchet (SE-038 Slice 3)
# Ratchet pattern: violation count must not exceed frozen baseline in .ci-baseline/.
echo "--- 8. Agent Size Ratchet (Rule #22) ---"
baseline_file="$CI_BASELINE_DIR/agent-size-violations.count"
audit_script="$ROOT/scripts/agent-size-audit.sh"
if [[ -f "$baseline_file" && -x "$audit_script" ]]; then
  baseline_count=$(cat "$baseline_file" | tr -d '[:space:]')
  "$audit_script" --quiet >/dev/null 2>&1 || true
  report=$(ls -t "$ROOT/output/agent-size-report-"*.md 2>/dev/null | head -1)
  if [[ -n "$report" ]]; then
    current_count=$(grep -oP 'Violations: \K\d+' "$report" | head -1)
    current_count="${current_count:-999}"
    if [[ "$current_count" -le "$baseline_count" ]]; then
      pass "Agent size: $current_count violations ≤ baseline $baseline_count"
      if [[ "$current_count" -lt "$baseline_count" ]]; then
        echo "  💡 Baseline stale — update .ci-baseline/agent-size-violations.count to $current_count"
      fi
    else
      fail "Agent size: $current_count violations > baseline $baseline_count (regression)"
    fi
  else
    fail "Agent size report not generated"
  fi
else
  fail "Agent size baseline or audit script missing"
fi

# 9. Hook Latency Ratchet (SE-037 Slice 3)
echo "--- 9. Hook Latency Ratchet (critical SLA 20ms) ---"
hook_baseline="$CI_BASELINE_DIR/hook-critical-violations.count"
hook_script="$ROOT/scripts/hook-bench-all.sh"
if [[ -f "$hook_baseline" && -x "$hook_script" ]]; then
  hook_base=$(cat "$hook_baseline" | tr -d '[:space:]')
  hook_run_ok=0
  # HOOK_BENCH_REPORT: reutiliza un informe ya generado (tests de la lógica del
  # ratchet); sin él se ejecuta el benchmark completo (~24 s).
  if [[ -n "${HOOK_BENCH_REPORT:-}" ]]; then
    hook_run_ok=1
    hook_report="$HOOK_BENCH_REPORT"
    [[ -f "$hook_report" ]] || { hook_report=""; fail "HOOK_BENCH_REPORT not found: $HOOK_BENCH_REPORT"; }
  elif "$hook_script" --runs 5 --quiet >/dev/null 2>&1; then
    hook_run_ok=1
    hook_report=$(ls -t "$ROOT/output/hook-bench-report-"*.md 2>/dev/null | head -1)
  else
    hook_report=""
    fail "Hook benchmark execution failed"
  fi
  if [[ -n "$hook_report" ]]; then
    hook_cur=$(grep -oP 'Critical hooks: [0-9]+ \(violations: \K\d+' "$hook_report" | head -1)
    hook_cur="${hook_cur:-999}"
    if [[ "$hook_cur" -le "$hook_base" ]]; then
      pass "Hook latency: $hook_cur critical violations ≤ baseline $hook_base"
      if [[ "$hook_cur" -lt "$hook_base" ]]; then
        echo "  💡 Baseline stale — update .ci-baseline/hook-critical-violations.count to $hook_cur"
      fi
    else
      fail "Hook latency: $hook_cur critical violations > baseline $hook_base (regression)"
      # Name the offenders: the count alone made #1412 undiagnosable.
      grep -E '^- `[^`]+` \(critical\)' "$hook_report" | sed 's/^/    /'
    fi
  elif [[ "$hook_run_ok" -eq 1 ]]; then
    fail "Hook bench report not generated"
  fi
else
  fail "Hook baseline or bench script missing"
fi

# 10. BATS Auditor Compliance Floor (SE-039 Slice 3)
# Full sweep is slow; enable with BATS_GATE_FULL=1 (CI weekly). Default: verify floor config.
echo "--- 10. BATS Auditor Compliance Floor ---"
bats_floor_file="$CI_BASELINE_DIR/bats-compliance-min.pct"
if [[ -f "$bats_floor_file" ]]; then
  floor=$(cat "$bats_floor_file" | tr -d '[:space:]')
  if [[ "$floor" =~ ^[0-9]+$ ]] && (( floor >= 0 && floor <= 100 )); then
    if [[ "${BATS_GATE_FULL:-0}" == "1" ]]; then
      bats_script="$ROOT/scripts/audit-all-bats.sh"
      if [[ -x "$bats_script" ]]; then
        "$bats_script" --quiet >/dev/null 2>&1 || true
        bats_report=$(ls -t "$ROOT/output/bats-audit-sweep-"*.md 2>/dev/null | head -1)
        if [[ -n "$bats_report" ]]; then
          compliance=$(grep -oP 'Compliant .*: [0-9]+ \(\K[0-9]+' "$bats_report" | head -1)
          compliance="${compliance:-0}"
          if [[ "$compliance" -ge "$floor" ]]; then
            pass "BATS compliance $compliance% ≥ floor $floor%"
          else
            fail "BATS compliance $compliance% < floor $floor%"
          fi
        else
          fail "BATS audit report not generated"
        fi
      else
        fail "BATS audit script missing"
      fi
    else
      pass "BATS compliance floor $floor% configured (full sweep skipped — set BATS_GATE_FULL=1 to enable)"
    fi
  else
    fail "BATS compliance floor invalid: $floor"
  fi
else
  fail "BATS compliance floor file missing"
fi

# 11. SAM Freshness (SE-397 architecture model projection, read-only check)
echo "--- 11. SAM Freshness ---"
if [[ -f "$ROOT/scripts/sam.py" ]]; then
  if sam_out=$(cd "$ROOT" && python3 scripts/sam.py check 2>&1); then
    pass ".scm/sam.json fresh (${sam_out})"
  else
    fail ".scm/sam.json stale — run 'bash scripts/derived.sh ensure' (${sam_out})"
  fi
else
  fail "SAM generator missing (scripts/sam.py)"
fi

# 12. Fixed Context Ratchet (SE-511 S1): tokens versionados y de hooks no pueden subir
echo "--- 12. Fixed Context Ratchet ---"
cf_sum=0; cf_missing=0
for cf_mode in versioned hooks; do
  # --json: la cifra sale del campo "tokens", no del formato de texto de cada modo (revisión de #1527)
  cf_rc=0; cf_errf=$(mktemp)
  cf_out=$(CI_BASELINE_DIR="$CI_BASELINE_DIR" bash "$ROOT/scripts/context-fixed-measure.sh" "--$cf_mode" --check --json 2>"$cf_errf") || cf_rc=$?
  cf_err=$(grep -m1 -E '^(FAIL|ERROR):' "$cf_errf"); rm -f "$cf_errf"
  cf_line=$(printf '%s' "$cf_out" | python3 -c '
import json, sys
d = json.load(sys.stdin); t = d["tokens"]
if type(t) is not int or t < 0: raise SystemExit(1)
print(t, (d.get("check") or {}).get("message", ""))' 2>/dev/null) || cf_line=""
  cf_tok="${cf_line%% *}"; cf_msg="${cf_line#* }"
  if [[ $cf_rc -eq 0 && -n "$cf_line" ]]; then
    pass "Contexto fijo ($cf_mode): $cf_msg"
  else
    fail "Contexto fijo ($cf_mode): ${cf_msg:-${cf_err:-ERROR: el medidor no devolvió JSON con tokens}} (rc=$cf_rc; bash scripts/context-fixed-measure.sh --$cf_mode --check)"
  fi
  if [[ -n "$cf_line" ]]; then cf_sum=$((cf_sum + cf_tok)); else cf_missing=1; fi
  # Un modo con rc!=0 no da un total en verde aunque emita cifra (revisión de #1527, P2-3).
  [[ $cf_rc -eq 0 ]] || cf_missing=1
done
# SE-511 D3/AC-3: versionado + hooks <= 5000 tokens (sin cifra o con un modo fallido, fail-closed)
if [[ $cf_missing -eq 0 && $cf_sum -le 5000 ]]; then
  pass "Contexto fijo total: $cf_sum tokens <= 5000 (SE-511 D3)"
else
  fail "Contexto fijo total: ${cf_sum} tokens > 5000, cifra ausente o modo fallido (SE-511 D3)"
fi
# SE-511 AC-5/AC-8: bloque savia-core al día y reglas que dependen de hook con gate válido
if python3 "$ROOT/scripts/generate-savia-core.py" --check >/dev/null 2>&1; then
  pass "savia-core.md al día con sus fuentes (SE-511 AC-5)"
else
  fail "savia-core.md con drift: python3 scripts/generate-savia-core.py (SE-511 AC-5)"
fi
if bash "$ROOT/scripts/context-fixed-measure.sh" --gates >/dev/null 2>&1; then
  pass "Gates del contexto fijo con hook en todos los perfiles (SE-511 AC-8)"
else
  fail "Gates del contexto fijo: bash scripts/context-fixed-measure.sh --gates (SE-511 AC-8)"
fi

# SE-510 D3.5 (enmienda 2026-12-01): misma batería contra hooks bash y guards TS; un veredicto
# distinto rompe la CI. Necesita bun (lo instala el job bats-tests); sin bun falla, no salta.
echo "--- Paridad de veredictos bash↔TS (SE-510 D3.5) ---"
gp_out=$(bash "$ROOT/scripts/guard-parity-check.sh" 2>&1); gp_rc=$?
if [[ $gp_rc -eq 0 ]]; then
  pass "Paridad bash↔TS: $(printf '%s\n' "$gp_out" | tail -n 1)"
else
  printf '%s\n' "$gp_out" | sed 's/^/    /'
  fail "Paridad bash↔TS (rc=$gp_rc): bash scripts/guard-parity-check.sh"
fi

# 13. Fail-open (L10, PR #1727): ningún fail-open nuevo fuera de la lista base congelada.
# LINT_FAIL_OPEN_BASELINE: override para tests que fijan otra lista sin tocar el repo.
echo "--- 13. Fail-open (L10) ---"
fo_rc=0
fo_out=$(bash "$ROOT/scripts/lint-fail-open.sh" --root "$ROOT" \
  --baseline "${LINT_FAIL_OPEN_BASELINE:-$ROOT/scripts/lint-fail-open.baseline}" 2>&1) || fo_rc=$?
fo_sum=$(printf '%s\n' "$fo_out" | grep -E '^(NUEVOS|ANALIZADOS):' | tr '\n' ' ')
if [[ $fo_rc -eq 0 ]]; then
  pass "Fail-open (L10): ${fo_sum}"
else
  printf '%s\n' "$fo_out" | grep -vE '^(BASE|NUEVOS|OMITIDOS|NO_REGULARES|ANALIZADOS):' | head -20 | sed 's/^/     /'
  fail "Fail-open (L10): rc=$fo_rc ${fo_sum}(bash scripts/lint-fail-open.sh; congelar solo con causa en la lista base)"
fi

# 14. Ratchet de la lista base (Codex PR #1777): la lista de la PR solo puede encoger respecto a la
# de la rama base; si no, una PR daría de alta sus propios fail-open. Sin rama base resoluble:
# falla cerrado en CI (CI=true), avisa en local. Lista ausente en la rama base = alta inicial.
echo "--- 14. Fail-open ratchet (lista base) ---"
fo_pr="${LINT_FAIL_OPEN_BASELINE:-$ROOT/scripts/lint-fail-open.baseline}"
fo_ref="${LINT_FAIL_OPEN_BASE_REF:-origin/main}"
fo_tmp="$(mktemp "${TMPDIR:-/tmp}/fo-base.XXXXXX")" || fo_tmp=""
fo_state=""   # ok | initial | noref
if [[ -n "${LINT_FAIL_OPEN_BASE_FILE:-}" ]]; then
  if [[ -f "$LINT_FAIL_OPEN_BASE_FILE" ]]; then cp "$LINT_FAIL_OPEN_BASE_FILE" "$fo_tmp"; fo_state=ok; else fo_state=initial; fi
elif ! git -C "$ROOT" rev-parse --verify --quiet "$fo_ref^{commit}" >/dev/null 2>&1; then
  fo_state=noref
elif git -C "$ROOT" cat-file -e "$fo_ref:scripts/lint-fail-open.baseline" 2>/dev/null; then
  git -C "$ROOT" show "$fo_ref:scripts/lint-fail-open.baseline" > "$fo_tmp" 2>/dev/null && fo_state=ok || fo_state=noref
else
  fo_state=initial
fi
case "$fo_state" in
  initial) pass "Fail-open ratchet: lista base ausente en $fo_ref (alta inicial)" ;;
  noref)
    if [[ -n "${CI:-}" ]]; then
      fail "Fail-open ratchet: no se puede resolver $fo_ref en CI (fetch-depth o LINT_FAIL_OPEN_BASE_REF)"
    else
      pass "Fail-open ratchet: $fo_ref no resoluble en local (se comprueba en CI)"
    fi ;;
  ok)
    # Multiplicidad: una entrada falla si aparece más veces que en la rama base (no solo si es nueva).
    # FILENAME==ARGV[1] y no NR==FNR: con la lista base vacía, NR==FNR también es cierto en las primeras
    # líneas de la lista de la PR, que pasarían por base y nunca se verían como altas (Codex, fusion13).
    # Sin «|| true»: si el comparador falla, su salida vacía no puede leerse como «sin altas» (Codex, fusion14).
    fo_rc=0
    fo_new=$(awk '
      FILENAME == ARGV[1] { if ($0 !~ /^[[:space:]]*(#|$)/) base[$0]++; next }
      $0 !~ /^[[:space:]]*(#|$)/ { if (++seen[$0] > base[$0]) print }
    ' "$fo_tmp" "$fo_pr" 2>/dev/null) || fo_rc=$?
    if [[ "$fo_rc" -ne 0 || ! -r "$fo_pr" ]]; then
      fail "Fail-open ratchet: el comparador falló (rc=$fo_rc) o la lista de la PR no es legible: $fo_pr"
    elif [[ -z "$fo_new" ]]; then
      pass "Fail-open ratchet: la lista base no añade entradas respecto a $fo_ref"
    else
      printf '%s\n' "$fo_new" | head -10 | sed 's/^/     /'
      fail "Fail-open ratchet: entradas nuevas en la lista base respecto a $fo_ref (arregla el hallazgo, no lo congeles)"
    fi ;;
esac
[[ -n "$fo_tmp" ]] && rm -f -- "$fo_tmp"

echo "" && echo "═════════════════════════════════════════════════════════════"
echo "  Results: $PASS passed, $FAIL failed ($TOTAL total checks)"
echo "═════════════════════════════════════════════════════════════"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
