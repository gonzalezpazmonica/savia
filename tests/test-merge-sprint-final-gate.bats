#!/usr/bin/env bats
# Ref: docs/specs/SE-433-merge-sprint.spec.md · endurecimiento de merge-sprint, pieza 2: revalidación justo antes de fusionar.
# El live_gate (STOP, grant, TTL) corre inmediatamente antes de la reserva F5; si falla no queda reserva ni PR fuera de Draft.
# El gh falso admite el gancho $FAKE/<pr>.on_draft (se ejecuta al leer isDraft, última lectura previa) y aplica --match-head-commit.

SCRIPT="scripts/merge-sprint.sh"
load helpers/merge-sprint-unguarded

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0   # los tests v1 no re-sincronizan; los v2 lo activan con v2_repo
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\n' > "$MERGE_SPRINT_POLICY"
  export FAKE="$TMPDIR_T/fake"; mkdir -p "$FAKE" "$TMPDIR_T/bin"
  # gh falso: estado en $FAKE/<pr>.{head,files,checks,state,base,repo,reopens,on_merge}, $FAKE/main_ci,
  # $FAKE/required (checks obligatorios de main), log de merges en $FAKE/merged y de llamadas en $FAKE/calls
  cat > "$TMPDIR_T/bin/gh" <<'EOF'
#!/usr/bin/env bash
F="$FAKE"; a="$*"; echo "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") ls "$F" | sed -n 's/^\([0-9]*\)\.head$/\1/p' | while read -r n; do [[ "$(cat "$F/$n.state" 2>/dev/null || echo OPEN)" == OPEN ]] && echo "$n"; done | sort -n ;;
  "pr view")
    n=$3
    case "$a" in
      *headRefOid*) if [[ -f "$F/$n.branch" ]]; then git --git-dir="$BARE" rev-parse "refs/heads/$(cat "$F/$n.branch")"; else cat "$F/$n.head"; fi ;;
      *headRefName*) cat "$F/$n.branch" ;;
      *baseRefName*) cat "$F/$n.base" 2>/dev/null || echo main ;;
      *headRepository*) cat "$F/$n.repo" 2>/dev/null || echo owner/repo ;;
      *mergeStateStatus*) cat "$F/$n.mss" 2>/dev/null || echo CLEAN ;;
      *isDraft*) [[ -f "$F/$n.on_draft" ]] && bash "$F/$n.on_draft"; cat "$F/$n.draft" 2>/dev/null || echo true ;;
      *mergedBy*) cat "$F/$n.merged_by" 2>/dev/null || echo executor ;;
      *mergeCommit*) [[ -f "$F/$n.on_mc" ]] && bash "$F/$n.on_mc"; [[ -f "$F/$n.mc_fail" ]] && exit 1; printf 'c%039d\n' "$n" ;;
      *state*) [[ -f "$F/$n.state_fail" ]] && exit 1
               [[ "$a" == *"-q .state"* && -f "$F/$n.on_f5state" ]] && bash "$F/$n.on_f5state"   # consulta de f5-state.sh
               cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks") printf 'CI\t%s\n' "$(cat "$F/$3.checks" 2>/dev/null || echo pass)" ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "pr edit") exit 1 ;;   # como en GitHub desde la deprecación de Projects (classic)
  "label list") cat "$F/labels" 2>/dev/null ;;
  "pr merge") m=""; prev=""; for x in "$@"; do [[ "$prev" == --match-head-commit ]] && m="$x"; prev="$x"; done
              [[ -n "$m" && "$m" != "$(cat "$F/$3.head")" ]] && { echo "head distinto" >&2; exit 1; }   # como GitHub
              # rama protegida «al día»: rechaza el merge si main no está integrada en la rama del PR
              if [[ -f "$F/$3.require_uptodate" ]] && ! git --git-dir="$BARE" merge-base --is-ancestor refs/heads/main "refs/heads/$(cat "$F/$3.branch")"; then
                echo BEHIND > "$F/$3.mss"; exit 1; fi
              if [[ -f "$F/$3.reject" ]]; then n=$(cat "$F/$3.reject"); (( n > 0 )) && { echo $((n-1)) > "$F/$3.reject"; exit 1; }; fi
              echo "$3" >> "$F/merged"; echo MERGED > "$F/$3.state"
              [[ -f "$F/$3.on_merge" ]] && GHPPID=$PPID bash "$F/$3.on_merge"; exit 0 ;;
  *)
    case "$a" in
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*protection/required_status_checks*) cat "$F/required" 2>/dev/null ;;
      api*/issues/*/events*) n=$(sed -E 's|.*/issues/([0-9]+)/events.*|\1|' <<<"$a"); cat "$F/$n.reopens" 2>/dev/null || echo 0 ;;
      api*check-runs*)
        if [[ -f "$F/main_ci.json" ]]; then   # filtro --jq REAL del ejecutor sobre check-runs de verdad
          expr=""; prev=""; for x in "$@"; do [[ "$prev" == --jq ]] && expr="$x"; prev="$x"; done
          jq -r "$expr" "$F/main_ci.json"
        else cat "$F/main_ci" 2>/dev/null || echo pass; fi ;;
      "api graphql"*isInMergeQueue*) echo false ;;   # sin cola de GitHub: ninguna PR está dentro
      "api user"*) echo executor ;;
      "api -X POST repos/"*"/issues/"*"/labels"*|"api -X DELETE repos/"*"/issues/"*"/labels/"*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
esac
EOF
  chmod +x "$TMPDIR_T/bin/gh"; export GH="$TMPDIR_T/bin/gh"; export PATH="$TMPDIR_T/bin:$PATH"
  echo CI > "$FAKE/required"
  # Repo git temporal con remoto bare: origin/main lleva el ejecutor y el clasificador de este árbol
  export BARE="$TMPDIR_T/origin.git"; git init -q --bare "$BARE"
  export MERGE_SPRINT_GIT_ROOT="$TMPDIR_T/clone"
  git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.email t@t; git -C "$MERGE_SPRINT_GIT_ROOT" config user.name t
  git -C "$MERGE_SPRINT_GIT_ROOT" config commit.gpgsign false
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  ms_unguarded_root "$TMPDIR_T/uroot" || return 1; SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"   # copia sin guardas: ver tests/helpers
  cp "$SCRIPT" scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/a.txt"; G add a.txt scripts; G commit -qm base; G branch -M main; G push -q origin main
}

G() { git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }
mkpr() { sha_of "$1" > "$FAKE/$1.head"; echo "$2" > "$FAKE/$1.files"; }
review() {
  local f="$TMPDIR_T/rev-$1-$3.md"
  echo "VERDICT: $2 pr=$1 sha=$(sha_of "$1") role=$3 tier=2 reviewer=rev-agent author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register "$1" "$f"
}
plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ]
  local d; d=$(echo "$output" | sed -n 's/^digest: //p')
  run bash "$SCRIPT" grant "$d"; [ "$status" -eq 0 ]
}
resv_files() { ls "$MERGE_SPRINT_HOME"/reservations/*/pr.merge__"$1".* 2>/dev/null || true; }

@test "E3 TTL: el grant caduca tras la primera validación → no se fusiona, sin reserva y la PR vuelve a Draft" {
  mkpr 60 "scripts/f1.sh"; review 60 APPROVE correctness; plan_and_grant
  cat > "$FAKE/60.on_draft" <<EOS
python3 - "$MERGE_SPRINT_HOME/grant.json" <<'PY'
import json,sys
p=sys.argv[1]; g=json.load(open(p)); g["expires_epoch"]=1; json.dump(g,open(p,"w"))
PY
EOS
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
  [[ "$output" == *"grant caducado"* ]]
  [ -z "$(resv_files 60)" ]
  grep -q "^pr ready 60 .*--undo" "$FAKE/calls"
  ! grep -q "^pr merge 60" "$FAKE/calls"
}

@test "E3 revoke: el grant se revoca tras la primera validación → STOP, sin reserva y la PR vuelve a Draft" {
  mkpr 61 "scripts/f2.sh"; review 61 APPROVE correctness; plan_and_grant
  echo "bash '$SCRIPT' revoke >/dev/null" > "$FAKE/61.on_draft"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [[ "$output" == *"STOP: grant_revocado #61"* ]]
  [ ! -s "$FAKE/merged" ]
  [ -z "$(resv_files 61)" ]
  grep -q "^pr ready 61 .*--undo" "$FAKE/calls"
}

@test "E3 orden: entre la revalidación y la orden de fusión no hay lecturas de red de la PR" {
  mkpr 62 "scripts/f3.sh"; review 62 APPROVE correctness; plan_and_grant
  run bash "$SCRIPT" run
  grep -qx 62 "$FAKE/merged"
  last=$(grep -n "isDraft" "$FAKE/calls" | tail -1 | cut -d: -f1)
  m=$(grep -n "^pr merge 62" "$FAKE/calls" | head -1 | cut -d: -f1)
  [ -n "$last" ] && [ -n "$m" ]
  # entre la última lectura previa (isDraft) y la fusión solo puede estar «pr ready»
  [ -z "$(sed -n "$((last+1)),$((m-1))p" "$FAKE/calls" | grep -v '^pr ready 62 ' || true)" ]
}

@test "E4 head: la cabeza cambia tras validar → la fusión se rechaza por --match-head-commit y no queda reserva" {
  mkpr 63 "scripts/f4.sh"; review 63 APPROVE correctness; plan_and_grant
  echo "echo bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb > '$FAKE/63.head'" > "$FAKE/63.on_draft"
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
  grep -q "^pr merge 63 -R .* --squash --match-head-commit $(sha_of 63)$" "$FAKE/calls"
  [ -z "$(resv_files 63)" ]
}

# Envuelve f5-state.sh de la copia sin guardas: tras `mark_submitted pr.merge <pr>` ejecuta $FAKE/<pr>.on_submitted.
# Es el último paso local antes de la orden de fusión (revalidación tras la reserva, hallazgo P2 de la revisión Codex).
hook_after_submit() {
  cat > "$TMPDIR_T/f5wrap.sh" <<EOW
#!/usr/bin/env bash
bash "$PWD/scripts/f5-state.sh" "\$@"; rc=\$?
[[ "\$1" == mark_submitted && -f "$FAKE/\$3.on_submitted" ]] && bash "$FAKE/\$3.on_submitted"
exit \$rc
EOW
  chmod +x "$TMPDIR_T/f5wrap.sh"
  # El blob de f5-state.sh se congela en el manifiesto: el envoltorio va en origin/main (el plan lo lee de ahí) y en la copia que corre.
  cp "$TMPDIR_T/f5wrap.sh" "$MERGE_SPRINT_GIT_ROOT/scripts/f5-state.sh"; G add scripts; G commit -qm "f5 envuelto"; G p""ush -q origin main
  mv -f "$TMPDIR_T/f5wrap.sh" "$MS_UNGUARDED/scripts/f5-state.sh"
}

@test "E5 TTL tras reservar: el grant caduca entre mark_submitted y la orden → sin merge, reserva liberada, PR a Draft" {
  mkpr 64 "scripts/f5.sh"; review 64 APPROVE correctness
  hook_after_submit; plan_and_grant
  cat > "$FAKE/64.on_submitted" <<EOS
python3 - "$MERGE_SPRINT_HOME/grant.json" <<'PY'
import json,sys
p=sys.argv[1]; g=json.load(open(p)); g["expires_epoch"]=1; json.dump(g,open(p,"w"))
PY
EOS
  run bash "$SCRIPT" run
  [[ "$output" != *"blob_f5"* ]]   # el gancho no debe romper la integridad: el rojo ha de ser por la revalidación
  [[ "$output" == *"grant caducado"* ]]
  [ ! -s "$FAKE/merged" ]
  ! grep -q "^pr merge 64" "$FAKE/calls"
  [ -z "$(resv_files 64)" ]
  grep -q "^pr ready 64 .*--undo" "$FAKE/calls"
}

@test "E5 revoke tras reservar: el grant se revoca entre mark_submitted y la orden → STOP, sin merge, reserva liberada" {
  mkpr 65 "scripts/f6.sh"; review 65 APPROVE correctness
  hook_after_submit; plan_and_grant
  echo "bash '$SCRIPT' revoke >/dev/null" > "$FAKE/65.on_submitted"
  run bash "$SCRIPT" run
  [[ "$output" != *"blob_f5"* ]]
  [ "$status" -eq 5 ]
  [[ "$output" == *"STOP: grant_revocado #65"* ]]
  [ ! -s "$FAKE/merged" ]
  ! grep -q "^pr merge 65" "$FAKE/calls"
  [ -z "$(resv_files 65)" ]
  grep -q "^pr ready 65 .*--undo" "$FAKE/calls"
}
