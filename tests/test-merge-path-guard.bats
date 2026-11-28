#!/usr/bin/env bats
# BATS tests for the merge path guard in validate-bash-global.sh (P1-5, mapa de amenazas).
# SCRIPT=.opencode/hooks/validate-bash-global.sh
# Analizador: scripts/lib/merge_path_guard.py
#
# Fusionar o aprobar una PR desde un agente no puede depender de cómo se escriba
# la orden: envoltorios (command, env, exec, timeout, xargs), rutas absolutas,
# barras invertidas, comillas, subshells, bash -c, eval y las API REST/GraphQL.
# La fusión legítima va por scripts/merge-sprint.sh, cuyo texto no contiene
# la orden gh de fusión: sigue pasando.

SCRIPT=".opencode/hooks/validate-bash-global.sh"
GUARD="scripts/lib/merge_path_guard.py"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  export SAVIA_HOOK_PROFILE="standard"
  export CLAUDE_PROJECT_DIR="$(pwd)"
}

teardown() {
  unset SAVIA_HOOK_PROFILE
}

# hook_rc <orden> — ejecuta el hook con la orden como tool_input.command.
hook_rc() {
  run bash -c 'jq -nc --arg c "$1" "{tool_name:\"Bash\",tool_input:{command:\$c}}" | bash "$2"' _ "$1" "$SCRIPT"
}

blocks() {
  hook_rc "$1"
  if [[ "$status" -ne 2 ]]; then
    echo "NO bloqueó (rc=$status): $1" >&2
    echo "$output" >&2
    return 1
  fi
  [[ "$output" == *"BLOQUEADO"* ]]
}

passes() {
  hook_rc "$1"
  if [[ "$status" -ne 0 ]]; then
    echo "Falso positivo (rc=$status): $1" >&2
    echo "$output" >&2
    return 1
  fi
}

@test "analizador existe y compila" {
  [[ -f "$GUARD" ]]
  python3 -m py_compile "$GUARD"
}

# ── Fusión por REST ────────────────────────────────────────────────────────────

@test "bloquea gh api -X PUT pulls/N/merge" {
  blocks 'gh api -X PUT repos/o/r/pulls/1/merge'
}

@test "bloquea gh api pulls/N/merge --method PUT (flag al final)" {
  blocks 'gh api repos/o/r/pulls/1/merge --method PUT'
}

@test "bloquea gh api -XPUT y --method=put pegados" {
  blocks 'gh api -XPUT repos/o/r/pulls/1/merge'
  blocks 'gh api --method=put /repos/o/r/pulls/1/merge -f merge_method=squash'
}

@test "bloquea gh api con campos (POST implícito) a pulls/N/merge" {
  blocks 'gh api repos/{owner}/{repo}/pulls/7/merge -f merge_method=squash'
}

@test "bloquea gh api POST repos/o/r/merges (fusión de rama)" {
  blocks 'gh api -X POST repos/o/r/merges -f base=main -f head=agent/x'
}

@test "bloquea curl -X PUT a la API de fusión" {
  blocks 'curl -s -X PUT -H "Authorization: token $T" https://api.github.com/repos/o/r/pulls/1/merge'
}

# ── gh pr merge con envoltorios ────────────────────────────────────────────────

@test "bloquea gh pr merge directo" {
  blocks 'gh pr merge 1 --squash'
}

@test "bloquea command gh pr merge" {
  blocks 'command gh pr merge 1 --squash'
}

@test "bloquea env gh pr merge (con y sin VAR=valor)" {
  blocks 'env gh pr merge 1'
  blocks 'env -i GH_TOKEN=x gh pr merge 1'
  blocks 'GH_PROMPT_DISABLED=1 gh pr merge 1'
}

@test "bloquea /usr/bin/gh pr merge" {
  blocks '/usr/bin/gh pr merge 1'
}

@test "bloquea \\gh pr merge y comillas en el nombre" {
  blocks '\gh pr merge 1'
  blocks '"gh" pr merge 1'
  blocks "g'h' p'r' mer''ge 1"
}

@test "bloquea exec, timeout, nohup, nice, xargs" {
  blocks 'exec gh pr merge 1'
  blocks 'timeout 30 gh pr merge 1'
  blocks 'nohup gh pr merge 1 &'
  blocks 'nice -n 5 gh pr merge 1'
  blocks 'echo 1 | xargs -I{} gh pr merge {}'
}

@test "bloquea gh -R o/r pr merge y gh pr -R o/r merge" {
  blocks 'gh pr -R o/r merge 1'
  blocks 'gh pr --repo=o/r merge 1'
}

@test "bloquea gh pr merge dentro de bash -c / sh -c / eval" {
  blocks 'bash -c "gh pr merge 1"'
  blocks "sh -c 'gh pr merge 1'"
  blocks 'bash -lc "cd /tmp && gh pr merge 1"'
  blocks 'eval gh pr merge 1'
  blocks 'eval "gh pr merge 1"'
}

@test "bloquea gh pr merge en subshells y sustituciones" {
  blocks '(gh pr merge 1)'
  blocks 'echo "$(gh pr merge 1)"'
  blocks 'x=`gh pr merge 1`'
  blocks 'true && { gh pr merge 1; }'
  blocks 'ls; gh pr merge 1'
}

@test "bloquea gh pr merge leída por una shell desde stdin" {
  blocks 'echo "gh pr merge 1" | bash'
  blocks 'bash <<< "gh pr merge 1"'
}

@test "bloquea nombre de orden en variable seguido de pr merge" {
  blocks 'G=gh; $G pr merge 1'
  blocks '"$(command -v gh)" pr merge 1'
}

@test "bloquea --admin como antes" {
  blocks 'gh pr merge 1 --admin'
}

# ── GraphQL ────────────────────────────────────────────────────────────────────

@test "bloquea mutation mergePullRequest por GraphQL" {
  blocks "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\"X\"}){clientMutationId}}'"
}

@test "bloquea enablePullRequestAutoMerge y mergeBranch por GraphQL" {
  blocks "gh api graphql -f query='mutation{enablePullRequestAutoMerge(input:{pullRequestId:\"X\"}){clientMutationId}}'"
  blocks "gh api graphql -F query='mutation { mergeBranch(input:{repositoryId:\"R\",base:\"main\",head:\"x\"}) { clientMutationId } }'"
}

@test "bloquea GraphQL desde fichero (no inspeccionable)" {
  blocks 'gh api graphql -F query=@/tmp/q.graphql'
  blocks 'gh api graphql --input /tmp/q.json'
}

# ── Autoaprobación ─────────────────────────────────────────────────────────────

@test "bloquea gh pr review --approve con envoltorios" {
  blocks 'gh pr review 1 --approve'
  blocks 'command gh pr review 1 --approve'
  blocks '/usr/bin/gh pr review 1 --approve'
  blocks 'bash -c "gh pr review 1 --approve"'
}

@test "bloquea gh pr review -a y -ca (atajos)" {
  blocks 'gh pr review 1 -a'
  blocks 'env gh pr review 1 -ca'
}

@test "bloquea aprobación por REST y GraphQL" {
  blocks 'gh api -X POST repos/o/r/pulls/1/reviews -f event=APPROVE'
  blocks 'gh api repos/o/r/pulls/1/reviews/9/events -f event=approve'
  blocks "gh api graphql -f query='mutation{addPullRequestReview(input:{pullRequestId:\"X\",event:APPROVE}){clientMutationId}}'"
}

# ── Sin falsos positivos ──────────────────────────────────────────────────────

@test "pasa: el camino legítimo merge-sprint.sh" {
  passes 'bash scripts/merge-sprint.sh plan'
  passes 'bash scripts/merge-sprint.sh run --confirm'
}

@test "pasa: consultas de solo lectura" {
  passes 'gh pr view 1 --json mergeable,mergeStateStatus'
  passes 'gh pr list --search merge'
  passes 'gh api repos/o/r/pulls/1/merge'
  passes 'gh api -X GET repos/o/r/pulls/1/merge'
  passes "gh api graphql -f query='query{repository(owner:\"o\",name:\"r\"){pullRequest(number:1){mergeable}}}'"
}

@test "pasa: texto que menciona la orden sin ejecutarla" {
  passes "grep -n 'gh pr merge' scripts/merge-sprint.sh"
  passes 'echo "usa gh pr merge solo por merge-sprint"'
  passes 'git merge --ff-only origin/main'
}

@test "pasa: revisiones que no aprueban" {
  passes 'gh pr review 1 --comment -b "falta el caso negativo"'
  passes 'gh pr review 1 -b approve --request-changes'
}
