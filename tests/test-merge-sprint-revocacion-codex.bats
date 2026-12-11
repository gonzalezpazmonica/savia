#!/usr/bin/env bats
# Casos adversariales independientes para la revocación y el registro de envíos.

SCRIPT="scripts/merge-sprint.sh"
load helpers/merge-sprint-unguarded
load helpers/merge-sprint-codex

setup() {
  TMPDIR_T=$(mktemp -d)
  export MERGE_SPRINT_TEST_MODE=2 MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\ndelegation_policy_sha256=\n' > "$MERGE_SPRINT_POLICY"
  export FAKE="$TMPDIR_T/gh-state"; mkdir -p "$FAKE" "$TMPDIR_T/bin"
  cat > "$TMPDIR_T/bin/gh" <<'GH'
#!/usr/bin/env bash
F="$FAKE"; a="$*"; printf '%s\n' "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") ls "$F" | sed -n 's/^\([0-9]*\)\.head$/\1/p' | while read -r n; do [[ "$(cat "$F/$n.state" 2>/dev/null || echo OPEN)" == OPEN ]] && echo "$n"; done | sort -n ;;
  "pr view")
    n=$3
    case "$a" in
      *headRefOid*) cat "$F/$n.head" ;;
      *headRefName*) echo "branch-$n" ;;
      *baseRefName*) cat "$F/$n.base" 2>/dev/null || echo main ;;
      *headRepository*) cat "$F/$n.repo" 2>/dev/null || echo owner/repo ;;
      *mergeStateStatus*) cat "$F/$n.mss" 2>/dev/null || echo CLEAN ;;
      *isDraft*) echo false ;;
      *mergedBy*) echo executor ;;
      *mergeCommit*) printf 'c%039d\n' "$n" ;;
      *'--json id'*) echo "PR_node_$n" ;;
      *state*)
        if [[ -f "$F/ready_state_revoke" && ! -f "$F/state_revoke_done" ]]; then
          touch "$F/state_revoke_done"; bash "$F/state_revoke_hook"
        fi
        cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks") [[ ! -f "$F/checks_hook" ]] || bash "$F/checks_hook"; printf 'CI\t%s\n' "$(cat "$F/$3.checks" 2>/dev/null || echo pass)" ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "pr edit") exit 1 ;;
  "pr merge")
    # El hook cambia la autorización antes de que el falso GH publique MERGED.
    [[ ! -f "$F/$3.before_merge" ]] || bash "$F/$3.before_merge"
    printf '%s\n' "$3" >> "$F/sent"
    echo MERGED > "$F/$3.state"
    exit 0 ;;
  *)
    case "$a" in
      api*protection/required_status_checks*) echo CI ;;
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*pulls/*/reviews*) exit 0 ;;
      api*/issues/*/events*) echo 0 ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;
      api*check-runs*) echo pass ;;
      "api graphql"*)
        case "$a" in
          *mergeQueue*) echo SQUASH ;;
          *isInMergeQueue*) [[ -e "$F/704.queued" ]] && echo true || echo false ;;
          *enqueuePullRequest*) touch "$F/704.queued"; echo 704 >> "$F/sent"; [[ ! -f "$F/704.after_enqueue" ]] || bash "$F/704.after_enqueue" ;;
          *dequeuePullRequest*|*disablePullRequestAutoMerge*) rm -f "$F/704.queued" ;;
          *) exit 1 ;;
        esac ;;
      "api user"*) echo executor ;;
      api\ -X\ POST\ repos/*/issues/*/labels*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
esac
GH
  chmod +x "$TMPDIR_T/bin/gh"; export GH="$TMPDIR_T/bin/gh"; export PATH="$TMPDIR_T/bin:$PATH"
  export BARE="$TMPDIR_T/origin.git"; git init -q --bare "$BARE"
  export MERGE_SPRINT_GIT_ROOT="$TMPDIR_T/clone"; git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.email test@example.invalid
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.name test
  git -C "$MERGE_SPRINT_GIT_ROOT" config commit.gpgsign false
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  ms_unguarded_root "$TMPDIR_T/uroot" || return 1
  SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"
  export SCRIPT
  cp "$SCRIPT" scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/base.txt"
  git -C "$MERGE_SPRINT_GIT_ROOT" add base.txt scripts
  git -C "$MERGE_SPRINT_GIT_ROOT" commit -qm base
  git -C "$MERGE_SPRINT_GIT_ROOT" branch -M main
  git -C "$MERGE_SPRINT_GIT_ROOT" push -q origin main
  echo CI > "$FAKE/required"
}

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }
mkpr() { sha_of "$1" > "$FAKE/$1.head"; echo "$2" > "$FAKE/$1.files"; }
review() {
  local f="$TMPDIR_T/review-$1.md"
  echo "VERDICT: APPROVE pr=$1 sha=$(sha_of "$1") role=correctness tier=2 reviewer=independent author=implementer p0=0 p1=0 p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register "$1" "$f"
  codex_approve "$1" "$(sha_of "$1")"   # I4: Codex sobre el SHA exacto en todos los tiers
}
plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ]
  local digest; digest=$(sed -n 's/^digest: //p' <<<"$output")
  run bash "$SCRIPT" grant "$digest"; [ "$status" -eq 0 ]
}

@test "STOP vacío detiene run igual que STOP con motivo" {
  mkpr 701 scripts/stop-empty.py; review 701
  plan_and_grant
  : > "$MERGE_SPRINT_HOME/STOP"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/sent" ]
  grep -q '"reason":"manual"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "revocación confirmada antes de enviar no emite la orden de fusión" {
  mkpr 702 scripts/revoke-before-send.py; review 702
  plan_and_grant
  cat > "$FAKE/checks_hook" <<'HOOK'
touch "$FAKE/ready_state_revoke"
HOOK
  printf 'bash "%s" revoke >/dev/null\n' "$SCRIPT" > "$FAKE/state_revoke_hook"
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/sent" ]
  [ "$status" -ne 0 ]
  [ ! -e "$FAKE/702.state" ] || [ "$(cat "$FAKE/702.state")" != MERGED ]
}

@test "serie: MERGED después de revocar registra envío e INCIDENT con motivo íntegro" {
  mkpr 703 scripts/revoke-after-send.py; review 703
  plan_and_grant
  reason='revocación confirmada después del envío: preservar íntegramente este detalle; sin truncamiento 0123456789 ABCDEFGHIJKLMNOPQRSTUVWXYZ'
  printf 'bash "%s" revoke >/dev/null\nprintf "%%s\\n" "%s" > "%s/STOP"\n' "$SCRIPT" "$reason" "$MERGE_SPRINT_HOME" > "$FAKE/703.before_merge"
  run bash "$SCRIPT" run
  [ -e "$FAKE/sent" ] && grep -qx 703 "$FAKE/sent"
  grep -q '"event":"MERGE_SENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -Fq "$reason" "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "cola: MERGED después de revocar registra envío e INCIDENT con motivo íntegro" {
  mkpr 704 scripts/queue-revoke.py; review 704
  plan_and_grant
  export MERGE_SPRINT_QUEUE=1
  reason='revocación en cola: incidente con detalle completo; conservar cada carácter sin recortar 9876543210'
  printf 'bash "%s" revoke >/dev/null\nprintf "%%s\\n" "%s" > "%s/STOP"\necho MERGED > "%s/704.state"\nrm -f "%s/704.queued"\n' \
    "$SCRIPT" "$reason" "$MERGE_SPRINT_HOME" "$FAKE" "$FAKE" > "$FAKE/704.after_enqueue"
  run bash "$SCRIPT" run
  [ -e "$FAKE/sent" ] && grep -qx 704 "$FAKE/sent"
  grep -q '"event":"MERGE_SENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -Fq "$reason" "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "registrar INCIDENT conserva el STOP existente y su motivo" {
  mkpr 705 scripts/stop-preserve.py; review 705
  plan_and_grant
  reason='STOP preexistente: motivo completo que no debe ser sustituido al registrar INCIDENT 11223344556677889900'
  printf 'bash "%s" revoke >/dev/null\nprintf "%%s\\n" "%s" > "%s/STOP"\n' \
    "$SCRIPT" "$reason" "$MERGE_SPRINT_HOME" > "$FAKE/705.before_merge"
  run bash "$SCRIPT" run
  [ -e "$FAKE/sent" ] && grep -qx 705 "$FAKE/sent"
  grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$(cat "$MERGE_SPRINT_HOME/STOP")" = "$reason" ]
}
