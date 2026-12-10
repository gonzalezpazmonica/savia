#!/usr/bin/env bats

# Regresiones adversariales de SE-433. No reutilizan los dobles de los bats
# históricos: cada caso fija su propio gh/git y estado temporal.

setup() {
  TEST_ROOT="$BATS_TEST_TMPDIR/merge-sprint-codex"
  BIN="$TEST_ROOT/bin"
  mkdir -p "$BIN"
  export TRACE="$TEST_ROOT/trace"
  export GH=gh
  export PATH="$BIN:$PATH"
  export SCRIPT="${MERGE_SPRINT_SCRIPT:-$BATS_TEST_DIRNAME/../scripts/merge-sprint.sh}"

  cat > "$BIN/gh" <<'GH'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$TRACE"
case "$*" in
  *check-runs*)
    printf '%s\n' "${GH_CHECK_RUNS:-ci\tcompleted\tsuccess}"
    ;;
  *headRefOid*) printf '%s\n' "${GH_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" ;;
  *'--jq .state'*) printf 'OPEN\n' ;;
  *'--jq .isDraft'*) printf 'false\n' ;;
  *'--jq .mergeCommit.oid'*) printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\n' ;;
  *'pr merge'*) printf 'merge %s\n' "$*" >> "$TRACE" ;;
  *) : ;;
esac
GH
  cat > "$BIN/git" <<'GIT'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >> "$TRACE"
case "$*" in
  *rev-parse*) printf 'cccccccccccccccccccccccccccccccccccccccc\n' ;;
  *) exit 0 ;;
esac
GIT
  cat > "$BIN/date" <<'DATE'
#!/usr/bin/env bash
printf 'date %s\n' "$*" >> "$TRACE"
if [[ "${1:-}" == +%s ]]; then printf '1790000000\n'; else exec /usr/bin/date "$@"; fi
DATE
  chmod +x "$BIN/gh" "$BIN/git" "$BIN/date"
  : > "$TRACE"
  # Confirma que el doble git del PATH es el que recibe el caso, no el Git del host.
  git rev-parse HEAD >/dev/null
}

extract_function() {
  local function_name="$1"
  awk -v name="$function_name" '
    $0 ~ "^" name "\\(\\) \\{" { printing=1 }
    printing { print }
    printing && /^}/ { exit }
  ' "$SCRIPT"
}

@test "CI solo acepta success, skipped o neutral explícitos; otros estados fallan cerrados" {
  eval "$(extract_function ci_full)"

  GH_CHECK_RUNS=$'unit\tcompleted\tsuccess'
  export GH_CHECK_RUNS
  run ci_full aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 0 ]

  ci_violations=()
  for allowed in skipped neutral; do
    GH_CHECK_RUNS=$(printf 'unit\tcompleted\t%s' "$allowed")
    export GH_CHECK_RUNS
    run ci_full aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    [ "$status" -eq 0 ] || ci_violations+=("$allowed fue rechazado")
  done

  for rejected in failure cancelled timed_out action_required stale unknown pending; do
    GH_CHECK_RUNS=$(printf 'unit\tcompleted\t%s' "$rejected")
    export GH_CHECK_RUNS
    run ci_full aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    [ "$status" -ne 0 ] || ci_violations+=("$rejected fue aceptado")
  done
  [ "${#ci_violations[@]}" -eq 0 ] || printf '%s\n' "${ci_violations[@]}" >&2
  [ "${#ci_violations[@]}" -eq 0 ]
}

@test "merge_at revalida TTL/grant antes de reservar y de fusionar, y fija el SHA en gh pr merge" {
  skip "pieza 2 (revalidación de grant/TTL junto a reserva y merge) lo cierra; fuera del alcance de la pieza 1 (CI fail-closed)"
  eval "$(extract_function merge_at)"
  eval "$(extract_function live_gate)"
  eval "$(extract_function grant_field)"
  GH=gh
  GH_HEAD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  export GH_HEAD
  DELEGATED=0
  STOPF="$TEST_ROOT/STOP"
  QUEUE=0
  READIED=""
  DIGEST=0123456789abcdef
  HOME_MS="$TEST_ROOT/state"
  mkdir -p "$HOME_MS"
  GRANT="$HOME_MS/grant.json"
  printf '{"digest":"%s","expires_epoch":4102444800}\n' "$DIGEST" > "$GRANT"

  wait_ci() { CI_ST=pass; }
  stop_gate() { :; }
  delegation_policy_enabled() { return 1; }
  pr_meta() { printf 'main gonzalezpazmonica/savia 0\n'; }
  mf_entry() { printf '{"base_ref":"main","head_repo":"gonzalezpazmonica/savia","reopens":0,"tier":1}\n'; }
  resv_head() { printf '%s/head\n' "$TEST_ROOT"; }
  f5() { printf 'f5 %s\n' "$*" >> "$TRACE"; }
  queue_set() { :; }
  queue_forget() { :; }
  : > "$TEST_ROOT/head"

  merge_at 17 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

  python3 - "$TRACE" <<'PY'
import sys
rows=open(sys.argv[1]).read().splitlines()
reserve=next(i for i,row in enumerate(rows) if row.startswith("f5 reserve "))
merging=next(i for i,row in enumerate(rows) if row.startswith("gh pr merge "))
gates=[i for i,row in enumerate(rows) if row == "date +%s"]
submitted=next(i for i,row in enumerate(rows) if row.startswith("f5 mark_submitted "))
last_pre_reserve_check=max(i for i,row in enumerate(rows) if row.startswith("gh pr view ") and ("--jq .state" in row or "--jq .isDraft" in row))
violations=[]
if not any(last_pre_reserve_check < i < reserve for i in gates):
    violations.append("falta revalidación junto a la reserva")
if not any(submitted < i < merging for i in gates):
    violations.append("falta revalidación junto al merge")
if "--match-head-commit aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" not in rows[merging]:
    violations.append("gh pr merge no fija el SHA revisado con --match-head-commit")
assert not violations, f"{'; '.join(violations)}; trace={rows}"
PY
}

@test "Codex APPROVE sobre el SHA exacto se exige al planificar y fusionar en todos los tiers" {
  skip "pieza 3 (Codex APPROVE en todos los tiers) lo cierra; fuera del alcance de la pieza 1 (CI fail-closed)"
  python3 - "$SCRIPT" <<'PY'
import sys
source=open(sys.argv[1], encoding="utf-8").read()
def body(name, next_name):
    start=source.index(name + "() {")
    end=source.index("\n" + next_name + "() {", start)
    return source[start:end]
violations=[]
plan=body("cmd_plan", "cmd_grant")
if 'external_ok "$n" "$head"' not in plan:
    violations.append("plan no exige Codex sobre el SHA exacto")
elif plan.index('external_ok "$n" "$head"') > plan.index('if (( tier == 4 )); then'):
    violations.append("la exigencia Codex del plan sigue limitada a tier 4")
merge=body("merge_at", "merged_count")
call='external_ok "$pr" "$s"'
if call not in merge:
    violations.append("merge_at no exige Codex sobre el SHA que va a fusionar")
elif merge.index(call) > merge.index("if (( DELEGATED )); then"):
    violations.append("la exigencia Codex del merge no es obligatoria en todos los tiers")
assert not violations, "; ".join(violations)
PY
}
