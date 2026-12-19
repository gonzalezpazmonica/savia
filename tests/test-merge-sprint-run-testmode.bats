#!/usr/bin/env bats
# Ref: docs/specs/SE-433-merge-sprint.spec.md — «run se niega a fusionar en modo de prueba».
# Hallazgo P1 de Codex sobre la PR #1787: run solo se negaba con MERGE_SPRINT_TEST_MODE=1; con 2 llegaba a gh pr merge.
# Un gh falso corre con el mismo usuario y podía reenviar al gh real. Ningún valor distinto de vacío o 0 puede fusionar.

SCRIPT="scripts/merge-sprint.sh"

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\ndelegation_policy_sha256=\n' > "$MERGE_SPRINT_POLICY"
  export FAKE="$TMPDIR_T/fake"; mkdir -p "$FAKE" "$TMPDIR_T/bin"
  # Mismo gh falso que test-merge-sprint.bats, reducido a lo que usan plan y run; registra cada llamada en $FAKE/calls.
  cat > "$TMPDIR_T/bin/gh" <<'EOF'
#!/usr/bin/env bash
F="$FAKE"; a="$*"; echo "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") ls "$F" | sed -n 's/^\([0-9]*\)\.head$/\1/p' | while read -r n; do [[ "$(cat "$F/$n.state" 2>/dev/null || echo OPEN)" == OPEN ]] && echo "$n"; done | sort -n ;;
  "pr view")
    n=$3
    case "$a" in
      *headRefOid*) cat "$F/$n.head" ;;
      *headRefName*) cat "$F/$n.branch" ;;
      *baseRefName*) echo main ;;
      *headRepository*) echo owner/repo ;;
      *mergeStateStatus*) echo CLEAN ;;
      *isDraft*) echo true ;;
      *mergedBy*) echo executor ;;
      *mergeCommit*) printf 'c%039d\n' "$n" ;;
      *state*) cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks") printf 'CI\tpass\n' ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "pr edit") exit 1 ;;
  "label list") exit 0 ;;
  "pr merge") echo "$3" >> "$F/merged"; echo MERGED > "$F/$3.state"; exit 0 ;;
  *)
    case "$a" in
      api*protection/required_status_checks*) echo CI ;;
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*pulls/*/reviews*) exit 0 ;;
      api*/issues/*/events*) echo 0 ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;
      api*check-runs*) echo pass ;;
      "api graphql"*isInMergeQueue*) echo false ;;
      "api user"*) echo executor ;;
      "api -X POST repos/"*"/issues/"*"/labels"*|"api -X DELETE repos/"*"/issues/"*"/labels/"*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
esac
EOF
  chmod +x "$TMPDIR_T/bin/gh"; export GH="$TMPDIR_T/bin/gh"; export PATH="$TMPDIR_T/bin:$PATH"
  export BARE="$TMPDIR_T/origin.git"; git init -q --bare "$BARE"
  export MERGE_SPRINT_GIT_ROOT="$TMPDIR_T/clone"
  git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  cp scripts/merge-sprint.sh scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/a.txt"
  G add a.txt scripts; G commit -qm base; G branch -M main; G push -q origin main
}

G() { git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }

# PR 10 lista para fusionar: plan, grant y reseña, todo en modo 2 (plan y grant no fusionan).
prepare_sprint() {
  sha_of 10 > "$FAKE/10.head"; echo "scripts/foo.sh" > "$FAKE/10.files"
  local f="$TMPDIR_T/rev.md"
  echo "VERDICT: APPROVE pr=10 sha=$(sha_of 10) role=correctness tier=2 reviewer=rev-agent author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register 10 "$f" >/dev/null
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ] || { echo "plan falló ($status): $output"; return 1; }
  local d; d=$(echo "$output" | sed -n 's/^digest: //p')
  run bash "$SCRIPT" grant "$d"; [ "$status" -eq 0 ]
  : > "$FAKE/calls"
}

assert_no_merge() {
  [ ! -e "$FAKE/merged" ] || { echo "se fusionó: $(cat "$FAKE/merged")"; return 1; }
  ! grep -qE '^pr merge|enqueuePullRequest|-X PUT .*/merge' "$FAKE/calls" || { echo "llamada de fusión: $(grep -E 'pr merge|enqueuePullRequest|/merge' "$FAKE/calls")"; return 1; }
}

@test "run con MERGE_SPRINT_TEST_MODE=2 se niega antes de leer nada y no llama a ninguna fusión" {
  prepare_sprint
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  [[ "$output" == *"modo de prueba"* ]] || { echo "mensaje inesperado: $output"; return 1; }
  assert_no_merge
}

@test "run con MERGE_SPRINT_TEST_MODE=1 se niega y no llama a ninguna fusión" {
  prepare_sprint
  MERGE_SPRINT_TEST_MODE=1 run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  assert_no_merge
}

@test "run con valores raros de MERGE_SPRINT_TEST_MODE (true, 02, espacios) falla cerrado sin fusionar" {
  prepare_sprint
  local v
  for v in true 02 " 2" "2 " " " "1 " "3" "-1"; do
    MERGE_SPRINT_TEST_MODE="$v" run bash "$SCRIPT" run
    [ "$status" -ne 0 ] || { echo "valor «$v» no falló cerrado"; return 1; }
    assert_no_merge
  done
}

@test "el rechazo de run en modo de prueba llega antes de comprobar el manifiesto" {
  # Sin plan ni manifiesto: el único motivo aceptable de rechazo es el modo de prueba, no «sin manifiesto».
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  [[ "$output" == *"modo de prueba"* ]] || { echo "mensaje inesperado: $output"; return 1; }
}

@test "ningún otro camino de merge_at es alcanzable fuera de cmd_run" {
  # Todas las fusiones pasan por merge_at; solo se la llama desde la rutina que cuelga de cmd_run, ya protegida.
  run grep -c 'merge_at "' "$SCRIPT"
  [ "$output" -eq 1 ]
  run grep -nE '\$GH pr merge|enqueuePullRequest' "$SCRIPT"
  [ "$status" -eq 0 ]
  local lines; lines=$(echo "$output" | cut -d: -f1 | tr '\n' ' ')
  # Todas las apariciones caen dentro de merge_at (líneas 1303-1470 aprox.); cmd_run se ubica después.
  local mstart cstart; mstart=$(grep -n '^merge_at()' "$SCRIPT" | cut -d: -f1); cstart=$(grep -n '^cmd_run()' "$SCRIPT" | cut -d: -f1)
  local l; for l in $lines; do [ "$l" -gt "$mstart" ] && [ "$l" -lt "$cstart" ]; done
}
