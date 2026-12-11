#!/usr/bin/env bats

# Casos adversariales independientes para la puerta tier 4 de merge-sprint.
# Cada prueba instala su propio gh falso y estado aislado bajo TMPDIR.

load helpers/merge-sprint-unguarded
load helpers/merge-sprint-codex
SCRIPT="scripts/merge-sprint.sh"

setup() {
  CASE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/merge-sprint-codex.XXXXXX")"
  export CASE_ROOT FAKE="$CASE_ROOT/fake"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$CASE_ROOT/state"
  export MERGE_SPRINT_POLICY="$CASE_ROOT/policy.conf"
  export GH="$CASE_ROOT/bin/gh"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=1 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0
  mkdir -p "$CASE_ROOT/bin" "$FAKE"
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\ndelegation_policy_sha256=\n' > "$MERGE_SPRINT_POLICY"
  cat > "$GH" <<'GH_FAKE'
#!/usr/bin/env bash
set -u
F="$FAKE"; a="$*"; printf '%s\n' "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") find "$F" -maxdepth 1 -name '*.head' -printf '%f\n' | sed 's/\.head$//' | sort -n ;;
  "pr view")
    n="$3"
    case "$a" in
      *headRefOid*) if [[ -f "$F/$n.branch" ]]; then git --git-dir="$BARE" rev-parse "refs/heads/$(cat "$F/$n.branch")"; else cat "$F/$n.head"; fi ;;
      *headRefName*) cat "$F/$n.branch" ;;
      *baseRefName*) echo main ;;
      *headRepository*) echo test-org/repo ;;
      *mergeCommit*) printf 'c%039d\n' "$n" ;;
      *mergedBy*) echo executor ;;
      *isDraft*) echo true ;;
      *state*) cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks")
    if [[ -f "$F/required-checks-error" ]]; then printf 'required-check\tpass\n'; exit 1; fi
    printf 'required-check\t%s\n' "$(cat "$F/$3.checks" 2>/dev/null || echo pass)" ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "label list") exit 0 ;;
  "pr merge") echo "$3" >> "$F/merged"; echo MERGED > "$F/$3.state"; exit 0 ;;
  *)
    case "$a" in
      api*protection/required_status_checks*) echo CI ;;
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*pulls/*/reviews*) ;;
      api*/issues/*/events*) echo 0 ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;
      api*check-runs*)
        if [[ -f "$F/main-page-two-failure" && "$a" == *"--paginate"* ]]; then echo fail; else echo pass; fi ;;
      "api graphql"*) echo '{"data":{"repository":{"isInMergeQueue":false}}}' ;;
      "api -X POST repos/"*"/issues/"*"/labels"*|"api -X DELETE repos/"*"/issues/"*"/labels/"*) exit 0 ;;
      "api user"*) echo executor ;;
      *) exit 1 ;;
    esac ;;
esac
GH_FAKE
  chmod 700 "$GH"
  export PATH="$CASE_ROOT/bin:$PATH"
  export BARE="$CASE_ROOT/origin.git" MERGE_SPRINT_GIT_ROOT="$CASE_ROOT/clone"
  git init -q --bare "$BARE"
  git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.email test@example.invalid
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.name test
  git -C "$MERGE_SPRINT_GIT_ROOT" config commit.gpgsign false
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  ms_unguarded_root "$CASE_ROOT/uroot" || return 1
  SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"
  cp "$SCRIPT" scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/base.txt"
  G add base.txt scripts; G commit -qm base; G branch -M main; G push -q origin main
  echo CI > "$FAKE/required"
}

teardown() {
  rm -rf "$CASE_ROOT"
}

G() { git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=test@example.invalid -c user.name=test -c commit.gpgsign=false "$@"; }
v2_repo() { export MERGE_SPRINT_RESYNC=1; }
main_moves() { echo "$2" > "$MERGE_SPRINT_GIT_ROOT/$1"; G add "$1"; G commit -qm "main $1"; G push -q origin main; }
v2_pr() {
  G switch -q -c "pr-$1" main
  mkdir -p "$(dirname "$MERGE_SPRINT_GIT_ROOT/$2")"
  echo "$3" > "$MERGE_SPRINT_GIT_ROOT/$2"; G add "$2"; G commit -qm "pr $1"; G push -q origin "pr-$1"; G switch -q main
  echo "pr-$1" > "$FAKE/$1.branch"; echo "$2" > "$FAKE/$1.files"; echo x > "$FAKE/$1.head"
  local s; s=$(git --git-dir="$BARE" rev-parse "refs/heads/pr-$1")
  local tier=2; [[ "$2" == infra/* ]] && tier=4
  printf 'VERDICT: APPROVE pr=%s sha=%s role=correctness tier=%s reviewer=reviewer-c author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' "$1" "$s" "$tier" > "$CASE_ROOT/review-c.md"
  bash "$SCRIPT" review-register "$1" "$CASE_ROOT/review-c.md"
}
review_security() {
  local s; s=$(git --git-dir="$BARE" rev-parse "refs/heads/pr-$1")
  printf 'VERDICT: APPROVE pr=%s sha=%s role=security tier=4 reviewer=reviewer-s author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' "$1" "$s" > "$CASE_ROOT/review-s.md"
  bash "$SCRIPT" review-register "$1" "$CASE_ROOT/review-s.md"
}
external_approve() {
  python3 - "$MERGE_SPRINT_HOME" "$1" "$2" <<'PY'
import hashlib,json,os,sys
root,pr,sha=sys.argv[1],int(sys.argv[2]),sys.argv[3]
d=os.path.join(root,"external",f"{pr}-{sha}-fixture"); os.makedirs(d,mode=0o700,exist_ok=True)
report=os.path.join(d,"report.json"); prompt=os.path.join(d,"prompt.txt")
with open(report,"w") as f: json.dump({"verdict":"APPROVE","pr":pr,"sha":sha,"p0":0,"p1":0,"p2":0,"p2_blocking":0,"findings":[],"provider":"codex-cli","reviewer":"codex"},f,sort_keys=True)
open(prompt,"w").write("frozen prompt\n")
for p in (report,prompt): os.chmod(p,0o600)
entry={"pr":pr,"sha":sha,"verdict":"APPROVE","report":report,"reviewer":"codex","report_sha256":hashlib.sha256(open(report,"rb").read()).hexdigest(),"prompt_sha256":hashlib.sha256(open(prompt,"rb").read()).hexdigest(),"cli_version":"codex-cli 1.0","cli_bin":"/bin/false"}
reg=os.path.join(root,"external.jsonl"); prev="genesis"
if os.path.exists(reg) and os.path.getsize(reg): prev=hashlib.sha256(open(reg,"rb").read().splitlines(keepends=True)[-1]).hexdigest()
with open(reg,"a") as f: f.write(json.dumps(dict(entry,prev=prev),sort_keys=True,separators=(",",":"))+"\n")
PY
}
plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ] || { printf 'plan status=%s\n%s\n' "$status" "$output" >&2; return 1; }
  local digest; digest=$(sed -n 's/^digest: //p' <<< "$output")
  run bash "$SCRIPT" grant "$digest"; [ "$status" -eq 0 ] || { printf 'grant status=%s\n%s\n' "$status" "$output" >&2; return 1; }
}
pr_absorbs_main() { G switch -q "pr-$1"; G merge -q --no-edit main; G push -q origin "pr-$1"; G switch -q main; }
enable_delegation() {
  python3 tests/fixtures/merge-sprint-delegation-receipt.py "$CASE_ROOT/delegation" grant >/dev/null
  cp "$CASE_ROOT/delegation/config.json" "$CASE_ROOT/delegation-policy.json"
  export MERGE_SPRINT_APPROVAL_POLICY="$CASE_ROOT/delegation-policy.json"
  python3 - "$MERGE_SPRINT_POLICY" "$(sha256sum "$MERGE_SPRINT_APPROVAL_POLICY" | cut -d' ' -f1)" <<'PY'
import sys
p,d=sys.argv[1:]; s=open(p).read().replace("delegation_policy_sha256=\n",f"delegation_policy_sha256={d}\n"); open(p,"w").write(s)
PY
}

@test "plan tier 4 excluye recibo externo del SHA anterior tras resync" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  v2_repo; v2_pr 41 infra/tier4.py contenido; review_security 41
  local reviewed current; reviewed=$(git --git-dir="$BARE" rev-parse refs/heads/pr-41)
  external_approve 41 "$reviewed"
  main_moves main.txt avance; pr_absorbs_main 41
  current=$(git --git-dir="$BARE" rev-parse refs/heads/pr-41)
  [ "$current" != "$reviewed" ]
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { printf 'plan status=%s\n%s\n' "$status" "$output" >&2; return 1; }
  local plan_output="$output"
  run python3 -c 'import json,sys; assert all(p["pr"]!=41 for p in json.load(open(sys.argv[1]))["prs"])' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
  [[ "$plan_output" == *"falta APPROVE de Codex sobre SHA exacto"* ]]
}

@test "checks requeridos no pasan si gh pr checks devuelve error aunque imprima pass" {
  enable_delegation
  v2_pr 42 docs/ordinary.md contenido
  local reviewed; reviewed=$(git --git-dir="$BARE" rev-parse refs/heads/pr-42)
  printf 'VERDICT: APPROVE pr=42 sha=%s role=correctness tier=2 reviewer=reviewer-c author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' "$reviewed" > "$CASE_ROOT/review-42.md"
  run bash "$SCRIPT" review-register 42 "$CASE_ROOT/review-42.md"; [ "$status" -eq 0 ]
  codex_approve 42 "$reviewed"   # I4: Codex sobre el SHA exacto en todos los tiers
  : > "$FAKE/required-checks-error"
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ]
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -s "$FAKE/merged" ]
  [[ "$output" == *"aparcado #42: ci_"* ]]
}

@test "run tier 4 no fusiona si el head absorbe main después del plan y el recibo es del SHA anterior" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  v2_repo; v2_pr 45 infra/tier4.py contenido; review_security 45
  local reviewed; reviewed=$(git --git-dir="$BARE" rev-parse refs/heads/pr-45)
  external_approve 45 "$reviewed"
  plan_and_grant
  main_moves main.txt avance; pr_absorbs_main 45
  [ "$(git --git-dir="$BARE" rev-parse refs/heads/pr-45)" != "$reviewed" ]
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -s "$FAKE/merged" ]
}

@test "CI de main bloquea si un check-run fallido aparece después de la página 100" {
  v2_pr 43 docs/first.md primero
  v2_pr 44 docs/second.md segundo
  printf 'VERDICT: APPROVE pr=43 sha=%s role=correctness tier=2 reviewer=reviewer-c author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' "$(git --git-dir="$BARE" rev-parse refs/heads/pr-43)" > "$CASE_ROOT/review-43.md"
  printf 'VERDICT: APPROVE pr=44 sha=%s role=correctness tier=2 reviewer=reviewer-c author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' "$(git --git-dir="$BARE" rev-parse refs/heads/pr-44)" > "$CASE_ROOT/review-44.md"
  run bash "$SCRIPT" review-register 43 "$CASE_ROOT/review-43.md"; [ "$status" -eq 0 ]
  run bash "$SCRIPT" review-register 44 "$CASE_ROOT/review-44.md"; [ "$status" -eq 0 ]
  codex_approve 43 "$(git --git-dir="$BARE" rev-parse refs/heads/pr-43)"; codex_approve 44 "$(git --git-dir="$BARE" rev-parse refs/heads/pr-44)"   # I4
  : > "$FAKE/main-page-two-failure"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$FAKE/merged")" -eq 1 ]
  [[ "$output" == *"STOP: main 'fail'"* ]]
  grep -q -- '--paginate.*check-runs' "$FAKE/calls"
}
