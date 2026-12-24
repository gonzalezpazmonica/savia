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
# Ref: docs/rules/domain/autonomous-safety.md (NUNCA merge sin grant expreso de la operadora)

SCRIPT=".opencode/hooks/validate-bash-global.sh"
GUARD="scripts/lib/merge_path_guard.py"

setup() {
  cd "$BATS_TEST_DIRNAME/../.."
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  export SAVIA_HOOK_PROFILE="standard"
  REPO_ABS="$(pwd)"
  # El hook mira la rama del repo `savia` donde corre (guard de commit en main): en el runner
  # de la nocturna el checkout está en main y `git -c alias.st=… st` salía bloqueado por eso,
  # no por el guard de fusiones. Se ejecuta desde un directorio sin git, ajeno a la rama.
  NEUTRO="$BATS_TEST_TMPDIR/neutro"; mkdir -p "$NEUTRO"
  export CLAUDE_PROJECT_DIR="$NEUTRO"
}

teardown() {
  unset SAVIA_HOOK_PROFILE
}

# hook_rc <orden> — ejecuta el hook con la orden como tool_input.command.
hook_rc() {
  run bash -c 'cd "$3" && jq -nc --arg c "$1" "{tool_name:\"Bash\",tool_input:{command:\$c}}" | bash "$2"' _ "$1" "$REPO_ABS/$SCRIPT" "$NEUTRO"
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

@test "bloquea la fusión partida con continuación de línea (bash la une antes de ejecutar)" {
  both_block $'g\\\nh pr merge 1'
  both_block $'gh pr mer\\\nge 1'
  both_block $'gh pr \\\nmerge 1'
  both_block $'gh api -X PUT repos/o/r/pulls/1/mer\\\nge'
}

@test "negativo: continuaciones legítimas pasan y un comentario acabado en \\ no esconde la línea siguiente" {
  passes $'gh pr view \\\n 1'
  passes $'gh pr create --draft \\\n --title x --body y'
  both_block $'echo a # nota \\\ngh pr merge 1'
}

@test "bloquea la fusión en la línea siguiente a un comentario (el salto sigue separando órdenes)" {
  both_block $'echo a # nota\ngh pr merge 1'
  both_block $'# paso 1\ngh pr merge 1'
  both_block $'ls # x\ngh api -X PUT repos/o/r/pulls/1/merge'
  both_block 'echo a#b; gh pr merge 1'
  both_block 'echo \ #; gh pr merge 1'
  both_block 'echo $(date)#; gh pr merge 1'
}

@test "bloquea comentario y continuación de línea juntos en la misma orden" {
  both_block $'echo a # nota \\\ngh pr mer\\\nge 1'
  both_block $'# nota \\\ngh pr \\\nmerge 1'
  both_block $'echo a\\\\\ngh pr mer\\\nge 1'
  both_block $'# x \\\ngh api -X PUT repos/o/r/pulls/1/mer\\\nge'
  both_block $'# x \\\ngh pr review 1 --app\\\nrove'
  # El `#` que la continuación pega a una palabra no abre comentario.
  both_block $'echo a\\\n#b; gh pr merge 1'
}

@test "bloquea la continuación entre \$ y lo que abre, con o sin comentario delante" {
  both_block $'gh pr $\\\n\'merge\' 1'
  both_block $'# x \\\ngh pr $\\\n\'merge\' 1'
  both_block $'# x \\\necho $\\\n(gh pr mer\\\nge 1)'
}

@test "bloquea la continuación con CRLF sin perder el salto que separa órdenes" {
  both_block $'gh pr mer\\\r\nge 1'
  both_block $'echo a\\\r\ngh pr merge 1'
  both_block $'# x \\\r\ngh pr mer\\\r\nge 1'
}

@test "bloquea tras un # que no abre comentario: dentro de \${…} y en un heredoc" {
  both_block 'echo ${X/ #/}; gh pr merge 1'
  both_block 'echo "${X:- #}" ${Y:-${Z} #}; gh pr merge 1'
  both_block $'cat <<EOF\n# $(gh pr merge 1)\nEOF'
  both_block $'cat <<-EOF\n\t# `gh pr merge 1`\n\tEOF'
  both_block $'cat <<EOF\n# $(gh pr me\\\nrge 1)\nEOF'
}

@test "bloquea tras un # dentro de la expresión de [[ =~ ]]" {
  both_block '[[ x =~ (#) ]]; gh pr merge 1'
  both_block '[[ x =~ ( #) ]] || gh pr merge 1'
  passes $'[[ x == y ]] # gh pr merge 1'
}

@test "negativo: comentarios tras \${…} y junto a un heredoc siguen sin bloquear" {
  passes 'echo ${X} # gh pr merge 1'
  passes $'cat <<EOF\n# titulo, can\'t stop\nEOF\ngh pr view 1 # gh pr merge 1'
  passes $'cat <<\'EOF\'\n# $(date) no ejecutar\nEOF'
  passes $'grep -c x <<< y # $(gh pr merge 1)'
}

@test "orden no tokenizable: la continuación al final de un comentario no esconde la línea siguiente" {
  both_block $'# nota\\\ngh pr merge 1\ncat <<EOF\nit\'s\nEOF'
  both_block $'# nota\\\ngh pr merge 1\necho "'
}

@test "orden no tokenizable: comentario acabado en barra y fusión partida a la vez" {
  both_block $'# nota\\\ngh pr mer\\\nge 1\ncat <<EOF\nit\'s\nEOF'
  both_block $'echo a # nota\\\r\ngh pr mer\\\r\nge 1\necho "'
}

@test "un comentario conservado con apóstrofo no esconde la fusión de la línea siguiente" {
  both_block $'cat <<EOF\nhola\nEOF\n# it\'s $(date)\ngh pr merge 1\n# it\'s'
  both_block $'cat <<EOF\nhola\nEOF\n# it\'s $(date)\ngh pr merge 1 # it\'s $(date)'
  both_block $'echo [[ x\n# it\'s\ngh pr merge 1\n# it\'s'
  both_block $'cat <<EOF\nhola\nEOF\n# it\'s $(date)\ngh pr review 1 --approve\n# it\'s'
}

@test "negativo: comentarios con apóstrofo junto a heredoc o [[ sin fusión pasan" {
  passes $'cat <<EOF\nhola\nEOF\n# it\'s $(date)\ngh pr view 1\n# it\'s'
  passes $'echo [[ x\n# it\'s\ngh pr view 1 # gh pr merge 1\n# it\'s'
}

@test "bloquea tras un # pegado a una palabra con un apóstrofo detrás (lo que main bloquea)" {
  both_block $'cat <<EOF\nrepo#12 isn\'t ready\nEOF\ngh pr merge 1\n# it\'s done'
  both_block $'cat <<\'EOF\'\nrepo#12 isn\'t ready\nEOF\ngh pr merge 1\n# it\'s done'
  both_block $'${X/ #}gh pr merge 1\n$e'
}

@test "negativo: consulta junto a un repo citado con # y apóstrofos pasa" {
  passes $'cat <<EOF\nrepo#12 isn\'t ready\nEOF\ngh pr view 1\n# it\'s done'
}

@test "negativo: el texto de un comentario no bloquea" {
  passes 'gh pr view 1 # luego: gh pr merge 1'
  passes $'# no ejecutar gh pr merge\ngh pr view 1'
  passes $'(ls)# gh pr merge 1\ngh pr view 1'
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

# ── Revisión HOLD (revisora-sonora-fusion): expansiones, script -qc, alias ─────
# Las entradas son las exactas de la revisión. Se prueban el hook y el analizador
# por separado: el hook debe llamar al analizador aunque no aparezca la palabra
# literal, y el analizador debe fallar cerrado ante expansiones en las posiciones
# que juzga (nombre, subcomando, verbo, endpoint, campos).

guard_blocks() {
  run bash -c 'printf "%s" "$1" | python3 -I "$2"' _ "$1" "$GUARD"
  if [[ "$status" -ne 3 ]]; then
    echo "analizador NO bloqueó (rc=$status): $1" >&2
    return 1
  fi
}

guard_passes() {
  run bash -c 'printf "%s" "$1" | python3 -I "$2"' _ "$1" "$GUARD"
  if [[ "$status" -ne 0 ]]; then
    echo "analizador: falso positivo (rc=$status): $1 -> $output" >&2
    return 1
  fi
}

both_block() { guard_blocks "$1" && blocks "$1"; }

@test "HOLD P1-1: comillas ANSI-C y expansiones en el verbo de gh pr" {
  both_block "gh pr mer\$'g'e 1"
  both_block 'gh pr m${X}erge 1'
  both_block 'gh pr m$(printf e)rge 1'
  both_block 'gh pr "$(printf merge)" 1'
}

@test "HOLD P1-1: expansiones en el endpoint REST de fusión" {
  both_block 'gh api -X PUT repos/o/r/pulls/1/mer${X}ge'
  both_block 'gh api -X PUT "repos/o/r/pulls/1/$(printf merge)"'
  both_block "gh api -X PUT repos/o/r/pulls/1/\$'\\x6d'erge"
  both_block "curl --request PUT https://api.github.com/repos/o/r/pulls/1/mer\$'g'e"
}

@test "HOLD P1-1: expansiones en la aprobación (flag y campo event)" {
  both_block "gh pr review 1 --appr\$'o've"
  both_block "gh api repos/o/r/pulls/1/reviews -f body=x -f event=APPR\$'O'VE"
  both_block 'gh api repos/o/r/pulls/1/reviews -f "event=$(printf APPROVE)"'
}

@test "HOLD P1-1: nombre de orden o subcomando construidos con expansiones" {
  both_block 'G=g; ${G}h pr merge 1'
  both_block 'gh p${X} merge 1'
  both_block "gh ap\$'i' -X PUT repos/o/r/pulls/1/merge"
}

@test "HOLD P1-2: GraphQL con campos expandidos no es inspeccionable" {
  both_block 'gh api graphql -f query="$(cat /tmp/q.graphql)"'
  both_block 'gh api graphql -f query="$Q"'
  both_block "gh ap\$'i' graphql -F query=@/tmp/q"
}

@test "HOLD P1-3: script y flock con -c agrupado" {
  both_block "script -qc 'gh pr merge 1' /dev/null"
  both_block "script --command='gh pr merge 1' /dev/null"
  both_block "flock -oc 'gh pr merge 1' /tmp/l"
  both_block "flock /tmp/l -c 'gh pr merge 1'"
}

@test "HOLD P1-3: gh alias que reescribe la fusión o la aprobación" {
  both_block "gh alias set mm 'pr merge'"
  both_block "gh alias set ok 'pr review --approve'"
  both_block "gh alias set --shell m 'gh pr merge \$1'"
  both_block "gh alias set m '!gh pr merge'"
  both_block 'gh alias import /tmp/aliases.yml'
}

@test "HOLD P2-1: intérpretes con -c/-e, ssh y tmux pasan por el texto" {
  both_block "python3 -c \"import os; os.system('gh pr merge 1')\""
  both_block "perl -e 'system(\"gh pr merge 1\")'"
  both_block "node -e 'require(\"child_process\").execSync(\"gh pr merge 1\")'"
  both_block 'ssh localhost gh pr merge 1'
  both_block "tmux new -d 'gh pr merge 1'"
}

@test "HOLD P2-2: escribir refs de rama base por la API" {
  both_block 'gh api repos/o/r/git/refs/heads/main -X PATCH -f sha=abc'
  both_block 'gh api -X DELETE repos/o/r/git/refs/heads/develop'
  both_block 'gh api -X PATCH repos/o/r/git/refs/heads/${B} -f sha=abc'
}

@test "HOLD: sin falsos positivos nuevos con expansiones legítimas" {
  guard_passes 'gh pr view "$N" --json mergeable'
  guard_passes 'gh api repos/$O/$R/pulls/1/merge'
  guard_passes "gh api graphql -f query='query(\$n:Int!){repository(owner:\"o\",name:\"r\"){pullRequest(number:\$n){mergeable}}}' -F n=1"
  guard_passes 'gh pr review 1 --comment -b "$BODY"'
  guard_passes 'gh pr review 1 --body="$B" --request-changes'
  guard_passes "echo \$'a\\tb'"
  guard_passes 'gh alias list'
  guard_passes "gh alias set co 'pr checkout'"
  guard_passes "python3 -c 'print(1)'"
  guard_passes 'ssh host uptime'
  guard_passes "script -qc 'make test' /dev/null"
  guard_passes 'gh api repos/o/r/git/refs/heads/main'
  guard_passes 'gh api -X PATCH repos/o/r/git/refs/heads/agent/x -f sha=abc'
  passes 'gh pr view "$N" --json mergeable'
  passes 'echo "$HOME"'
}

@test "HOLD P2-1: at por stdin y texto codificado hacia una shell" {
  both_block "at now <<< 'gh pr merge 1'"
  both_block "echo 'gh pr merge 1' | at now"
  both_block 'echo Z2ggcHIgbWVyZ2UgMQ== | base64 -d | bash'
  both_block 'xxd -r -p /tmp/x | sh'
  guard_passes 'echo hola | base64 -d'
  guard_passes 'at -l'
}

@test "HOLD P1-1: sin ninguna palabra literal, el atajo inicial del hook no deja pasar" {
  both_block "\${G}h pr mer\$'g'e 1"
  both_block "\${G}\${H} \${P}r m\${X}erge 1"
}

# ── Revisión r1 (HOLD): fusiones en una sola orden que aún pasaban ─────────────

@test "HOLD r1 P1-1: la orden entera en una variable sin argumentos visibles" {
  both_block "c='gh pr merge 1'; \$c"
  both_block "read -r c <<< 'gh pr merge 1'; \$c"
  both_block 'IFS=_; c=gh_pr_merge_1; $c'
  guard_passes "c='ls -la'; \$c"
  guard_passes 'CMD=make; $CMD test'
}

@test "HOLD r1 P1-2: shell con guion o -c en una sustitución" {
  both_block 'bash -c "$(echo gh pr merge 1)"'
  both_block 'bash <(echo gh pr merge 1)'
  both_block "sh <(printf 'gh pr merge 1')"
  guard_passes 'bash -c "$(echo ls)"'
  guard_passes 'bash <(echo echo hola)'
}

@test "HOLD r1 P1-3: xargs mete en gh el verbo que lee por stdin" {
  both_block 'echo merge 1 | xargs gh pr'
  both_block "echo 'pr merge 1' | xargs gh"
  both_block 'xargs -I{} gh pr {} 1 <<< merge'
  both_block 'xargs gh pr < /tmp/args'
  guard_passes 'echo 1 2 | xargs gh pr view'
  guard_passes 'ls | xargs wc -l'
}

@test "HOLD r1 P1-4: busybox sh -c y busybox ash -c" {
  both_block "busybox sh -c 'gh pr merge 1'"
  both_block "busybox ash -c 'gh pr merge 1'"
  guard_passes "busybox sh -c 'ls'"
  guard_passes 'busybox ls -la'
}

@test "HOLD r1: variantes de la misma clase (sustitución, printf -v, IFS, xargs -i, toybox)" {
  both_block '$(echo gh pr merge 1)'
  both_block 'c=$(echo gh pr merge 1); $c'
  both_block "printf -v c 'gh pr merge 1'; \$c"
  both_block "c='gh pr'; \$c merge 1"
  both_block 'IFS=x; c=ghxprxmergex1; $c'
  both_block 'xargs -i gh pr {} 1 <<< merge'
  both_block 'echo --approve | xargs gh pr review 1'
  both_block "toybox sh -c 'gh pr merge 1'"
  both_block 'c=(gh pr merge 1); "${c[@]}"'
  guard_passes 'for f in a.sh b.sh; do bash "$f"; done'
  guard_passes 'bash -c "$(cat install.sh)"'
}

# ── Revisión r1 (reanudación, HOLD): subcomando en variable, here-string, xargs con -c, parallel ──

@test "HOLD r1b P1-1: subcomando de gh en una variable de varias palabras" {
  both_block "d='pr merge 1'; gh \$d"
  both_block "c=gh; d='pr merge 1'; \$c \$d"
  both_block 'd=(pr merge 1); gh "${d[@]}"'
  both_block 'set -- pr merge 1; gh "$@"'
  both_block 'IFS=_; d=pr_merge_1; gh $d'
  guard_passes "d='pr view 1'; gh \$d"
  guard_passes 'set -- pr list; gh "$@"'
  guard_passes 'gh $SUB --version'
}

@test "HOLD r1b P1-2: xargs con el verbo en un here-string" {
  both_block "xargs gh pr <<< 'merge 1'"
  both_block "xargs gh <<< 'pr merge 1'"
  both_block "busybox xargs gh pr <<< 'merge 1'"
  guard_passes "xargs gh pr view <<< '1'"
  guard_passes "xargs echo <<< 'hola'"
}

@test "HOLD r1b P1-3: xargs entrega el guion a bash -c o sh -c" {
  both_block "echo 'gh pr merge 1' | xargs -0 bash -c"
  both_block "echo 'gh pr merge 1' | xargs -0 sh -c"
  both_block "echo \"'gh pr merge 1'\" | xargs bash -c"
  both_block "xargs -0 sh -c <<< 'gh pr merge 1'"
  guard_passes "ls | xargs -n1 bash -c 'echo \"\$0\"'"
  guard_passes 'xargs -n1 echo'
}

@test "HOLD r1b P1-4: GNU parallel como envoltorio" {
  both_block "parallel ::: 'gh pr merge 1'"
  both_block "echo 'gh pr merge 1' | parallel"
  both_block 'parallel gh pr ::: merge'
  both_block 'parallel -j1 gh pr {} 1 ::: merge'
  guard_passes 'parallel echo ::: a b'
  guard_passes 'parallel -j2 gzip ::: a.txt b.txt'
}

@test "HOLD r1b: variantes (valores concatenados, parallel con {1}, sem, -a) y bash -n" {
  both_block 'd="pr mer"; e="ge 1"; gh $d$e'
  both_block 'a="gh pr mer"; b="ge 1"; $a$b'
  both_block 'parallel gh pr {1} {2} ::: merge ::: 1'
  both_block "parallel gh {} ::: 'pr merge 1'"
  both_block 'sem gh pr merge 1'
  both_block 'parallel -a /tmp/f gh pr'
  both_block 'env parallel -q gh pr ::: merge'
  guard_passes 'x=1; y=2; echo $x$y'
  guard_passes 'parallel gh pr view {} ::: 1 2 3'
  guard_passes "find . -name '*.sh' | xargs bash -n"
  guard_passes "find . -name '*.sh' | parallel bash -n"
}

# HOLD r2 P2-2: el marcador de xargs -I solo bloquea en una posición juzgada (subcomando de gh,
# verbo de pr, api o guion de shell); detrás de un verbo ya resuelto es un argumento más.
@test "HOLD r2 P2-2: xargs -I con el marcador detrás de un verbo resuelto pasa" {
  guard_passes "gh pr list --json number -q '.[].number' | xargs -I{} gh pr checks {}"
  passes "gh pr list --json number -q '.[].number' | xargs -I{} gh pr checks {}"
  guard_passes 'xargs -I{} gh pr view {}'
  guard_passes 'xargs -I % gh pr view %'
  guard_passes 'xargs -I{} gh pr view -R o/r {}'
  passes 'xargs -I % gh pr view %'
}

@test "HOLD r2 P2-2: xargs -I con el marcador en una posición juzgada sigue bloqueando" {
  both_block 'xargs -I{} gh pr {} 1'
  both_block 'xargs -I{} gh {} merge 1'
  both_block 'xargs -I{} gh pr merg{} 1'
  both_block 'xargs -I{} gh pr -R {} {} 1'
  both_block 'xargs -I{} gh api {}'
  both_block 'xargs -I{} gh pr merge {}'
  both_block 'xargs -I{} gh pr review --approve {}'
  both_block 'xargs -I{} bash -c {}'
  both_block 'xargs -I{} sh -c "echo {}"'
  both_block 'xargs -I{} curl {}'
}

# HOLD r3 P1-1/P1-2 (causa común): antes del subcomando de gh y del verbo de gh pr, una opción
# que el analizador no conoce puede llevar valor (gh pr -R o/r merge) y comerse el token
# siguiente. La zona previa al verbo es cerrada: solo opciones conocidas; una opción con el
# nombre sin resolver ($f, $(…), ${X:-R}) o con el marcador de xargs -I bloquea (fail-closed).
@test "HOLD r3 P1-1: el marcador de xargs -I en una opción antes del verbo bloquea" {
  both_block 'echo R | xargs -I{} gh pr -{} o/r merge 1'
  both_block 'echo repo | xargs -I{} gh pr --{} o/r merge 1'
  both_block 'echo R | xargs -I{} gh pr -{} o/r review 1 --approve'
  both_block 'echo R | xargs -I{} gh -{} o/r pr merge 1'
}

@test "HOLD r3 P1-2: el nombre de una opción construido con una expansión antes del verbo bloquea" {
  both_block 'f=R; gh pr -$f o/r merge 1'
  both_block 'gh pr -$(echo R) o/r merge 1'
  both_block 'gh pr -${X:-R} o/r review 1 -a'
  both_block 'f=repo; gh pr --$f o/r merge 1'
  both_block 'f=R; gh -$f o/r pr merge 1'
  both_block 'gh pr --bogus o/r merge 1'
}

@test "HOLD r3: la zona cerrada antes del verbo no bloquea órdenes legítimas" {
  guard_passes 'xargs -I{} gh pr view {}'
  guard_passes 'f=x; gh pr view 1 -$f'
  guard_passes 'echo X | xargs -I{} gh pr view 1 -{} merge'
  guard_passes 'gh pr -R o/r list'
  guard_passes 'gh pr --repo=o/r list'
  guard_passes 'gh pr -Ro/r view 1'
  guard_passes 'gh pr --help'
  guard_passes 'gh --version'
  guard_passes 'gh $SUB --version'
  passes 'f=x; gh pr view 1 -$f'
  passes 'gh pr -R o/r list'
}

# HOLD r4 P1-1: con el nombre de la orden sin resolver ($(echo gh), ${G:-gh}, "$G") la zona
# previa al verbo no era cerrada: -$f se trataba como booleana y o/r pasaba por verbo. Una opción
# con el NOMBRE sin resolver en esa zona bloquea; las opciones literales siguen sin juzgarse.
@test "HOLD r4 P1-1: orden sin resolver con una opción construida con una expansión antes del verbo bloquea" {
  both_block 'f=R; $(echo gh) pr -$f o/r merge 1'
  both_block 'f=R; ${G:-gh} pr -$f o/r merge 1'
  both_block 'f=R; `echo gh` pr -$f o/r merge 1'
  both_block 'f=R; $(printf gh) pr -$f o/r merge 1'
  both_block 'f=R; "$G" pr -$f o/r merge 1'
  both_block 'f=R; "$G" pr -$f o/r review 1 -a'
}

@test "HOLD r4 P1-1: orden sin resolver con opciones literales o detrás del verbo sigue pasando" {
  guard_passes '"$EDITOR" -x file.txt'
  guard_passes '$PAGER -R log.txt'
  guard_passes 'f=x; "$G" pr view 1 -$f'
  passes '"$EDITOR" -x file.txt'
  passes '$PAGER -R log.txt'
}

# HOLD r5 P1-1: el endpoint se comparaba sin normalizar. curl colapsa los segmentos de punto
# (/x/../merge) y GitHub decodifica %XX (merg%65): llegan a PUT pulls/<n>/merge.
@test "HOLD r5 P1-1: endpoint de fusión con %XX, // o segmentos de punto bloquea" {
  both_block 'curl -X PUT https://api.github.com/repos/o/r/pulls/1/x/../merge'
  both_block 'curl -XPUT https://api.github.com/repos/o/r/pulls/1/merg%65'
  both_block 'gh api repos/o/r/pulls/1/merg%65 -X PUT'
  both_block 'gh api repos/o/r/pulls/1/%6Derge -X PUT'
  both_block 'gh api repos/o/r/pulls/1//merge -X PUT'
  both_block 'gh api repos/o/r/pulls/1/./merge -X PUT'
  both_block 'gh api repos/o/r/pulls/1/x/../merge -X PUT'
  both_block 'curl -X POST https://api.github.com/repos/o/r/pulls/1/x%2F..%2Fmerge'
  both_block 'gh api -X POST repos/o/r/pulls/1/review%73 -f event=APPROVE'
}

@test "HOLD r5 P1-1: escritura con la ruta ofuscada bloquea aunque no se vea el destino (fail-closed)" {
  guard_blocks 'gh api -X POST repos/o/r/%69ssues/1/comments -f body=x'
  guard_blocks 'curl -X PATCH https://api.github.com/repos/o/r//issues/1'
}

@test "HOLD r5 P1-1: lecturas y escrituras limpias siguen pasando" {
  guard_passes 'gh api repos/o/r/pulls/1/merge'
  guard_passes 'gh api -X POST repos/o/r/issues/1/comments -f body="50% hecho"'
  guard_passes 'curl -X POST "https://example.com/api/items?q=a%20b"'
  guard_passes 'curl https://api.github.com/repos/o/r/pulls/1/x/../merge'
  passes 'gh api -X POST repos/o/r/issues/1/comments -f body="50% hecho"'
}

# HOLD r5 P1-2: la configuración de git que ejecuta órdenes (alias con !, pager, editor,
# ssh, helper) lleva el texto a la vista y no se juzgaba.
@test "HOLD r5 P1-2: git -c con alias !, pager, editor o ssh que fusiona bloquea" {
  both_block "git -c alias.x='!gh pr merge 1' x"
  both_block 'git -c alias.x=!gh\ pr\ merge\ 1 x'
  both_block "git -c core.pager='gh pr merge 1' log"
  both_block "git -c core.sshCommand='gh pr merge 1' fetch"
  both_block "git -c sequence.editor='gh pr review 1 -a' rebase -i HEAD~2"
  both_block "git --config-env=alias.x=X x"
  both_block "git -c alias.x='!\$Y' x"
}

@test "HOLD r5 P1-2: variables de git o de entorno que ejecutan una orden que fusiona bloquean" {
  both_block "GIT_PAGER='gh pr merge 1' git log"
  both_block "PAGER='gh pr merge 1' git log"
  both_block "env GIT_EDITOR='gh pr merge 1' git commit"
  both_block "GIT_SSH_COMMAND='gh pr merge 1' git fetch"
  both_block "EDITOR='gh pr merge 1' VISUAL=vi git commit"
  both_block "GIT_CONFIG_PARAMETERS=\"'alias.x=!gh pr merge 1'\" git x"
}

@test "HOLD r5 P1-2: configuración de git legítima sigue pasando" {
  guard_passes "git -c core.pager='less -R' log"
  guard_passes "git -c user.name='Ana' -c alias.st=status st"
  guard_passes "GIT_PAGER=cat git log --oneline"
  guard_passes "git -c alias.lg='!git log --oneline' lg"
  passes "git -c core.pager='less -R' log"
}

# HOLD r5 P2-1/P2-2 (seguridad): intérpretes con la orden en lista y otros ejecutores de texto.
@test "HOLD r5 P2-1: intérpretes con la orden de gh en forma de lista bloquean" {
  both_block "python3 -c \"import subprocess;subprocess.run(['gh','pr','merge','1'])\""
  both_block "node -e \"require('child_process').execFileSync('gh',['pr','merge','1'])\""
  both_block "perl -e 'system(\"gh\",\"pr\",\"merge\",\"1\")'"
  both_block "ruby -e 'system(\"gh\", \"pr\", \"review\", \"1\", \"--approve\")'"
  guard_passes "python3 -c \"import subprocess;subprocess.run(['gh','pr','view','1'])\""
}

@test "HOLD r5 P2-2: make y editores con órdenes en el texto bloquean" {
  both_block "make -f /dev/stdin <<<'all:; gh pr merge 1'"
  both_block "vim -c '!gh pr merge 1' -c q"
  both_block "nvim '+!gh pr merge 1' +q"
  guard_passes "make -j4 test"
  guard_passes "vim -c 'set nu' file.txt"
}

# HOLD pr1706-r1 P1-1: git config escribe una clave que ejecuta (alias !, pager, sshCommand,
# editor). La configuración persiste y la orden que la dispara llega después sin nada que juzgar.
@test "HOLD pr1706-r1 P1-1: git config que escribe una clave que ejecuta una fusión bloquea" {
  both_block "git config alias.x '!gh pr merge 1' && git x"
  both_block "git config --local alias.x '!gh pr merge 1'"
  both_block "git config set alias.x '!gh pr merge 1'"
  both_block "git config --global core.pager 'gh pr merge 1' && git log"
  both_block "git config core.sshCommand 'gh pr merge 1'"
  both_block "git config --replace-all core.editor 'gh pr review 1 -a'"
  both_block "git config --add alias.x '!sh -c \"gh pr merge 1\"'"
  both_block "git config -f .git/config alias.x '!gh pr merge 1'"
  both_block "git -C repo config --file=x --system alias.x '!gh pr merge 1'"
  both_block "git config set --comment=c alias.x '!gh pr merge 1'"
  # El valor de la opción no es la clave: con -f/--comment mal saltados se leería core.pager=alias.x.
  both_block "git config --file core.pager alias.x '!gh pr merge 1'"
  both_block "git config set --comment core.pager alias.x '!gh pr merge 1'"
  # Una opción con valor que el guard no conoce no desplaza la clave fuera del juicio.
  both_block "git config --opcion-nueva v alias.x '!gh pr merge 1'"
  guard_passes "git config --opcion-nueva v user.name Ana"
}

@test "HOLD pr1706-r1 P1-1: git config con la clave o el valor que ejecuta en una expansión bloquea" {
  both_block 'git config alias.x "!$Y"'
  both_block 'git config core.pager "$(cat p)"'
  both_block 'git config "$K" "$V"'
  both_block 'git config set "$K" x'
}

@test "HOLD pr1706-r1 P1-1: git config legítima sigue pasando" {
  guard_passes "git config user.name Ana"
  guard_passes "git config --get alias.x"
  guard_passes "git config get alias.x"
  guard_passes "git config --list"
  guard_passes "git config --unset alias.x"
  guard_passes 'git config user.name "$NAME"'
  guard_passes 'git config --get "$K"'
  guard_passes "git config --global core.pager 'less -R'"
  guard_passes "git config core.editor 'code --wait'"
  guard_passes "git config alias.lg '!git log --oneline'"
  guard_passes "git config alias.st status"
  passes "git config user.name Ana"
}

# HOLD pr1706-r2 P1-1: el valor que va detrás de la clave es valor aunque empiece por «-»;
# un alias sin ! admite un -c anidado que ejecuta (git 2.53: git m imprime PWNED).
@test "HOLD pr1706-r2 P1-1: git config con el valor del alias que empieza por -c bloquea" {
  both_block "git config --global alias.m '-c \"alias.y=!gh pr merge 1\" y' && git m"
  both_block "git config alias.m '-c core.pager=gh\\ pr\\ merge\\ 1 log'"
  both_block "git config set alias.m '-c \"alias.y=!gh pr merge 1\" y'"
  # Una opción desconocida detrás de la clave no se salta: fail-closed.
  both_block "git config alias.m '!gh pr merge 1' --opcion-nueva"
  both_block "git config alias.x status --opcion-nueva"
  guard_passes "git config user.name -Ana-"
  guard_passes "git config alias.l '-c color.ui=always log'"
  guard_passes "git config alias.x status --global"
  guard_passes "git config user.name Ana --file f"
}

# HOLD pr1706-r2 P1-2: git añade los argumentos de la invocación al alias; un alias que
# deja el subcomando o el verbo de gh abierto fusiona con los argumentos que lleguen.
@test "HOLD pr1706-r2 P1-2: alias de git que deja abierto el verbo de gh bloquea" {
  both_block "git -c alias.x='!gh pr' x merge 1"
  both_block "git -c alias.x='!gh' x pr merge 1"
  both_block "git config alias.g '!gh pr'"
  both_block "git config alias.g '!gh'"
  # Con los argumentos reales visibles también se juzga la orden completa.
  both_block "git -c alias.x='!gh pr merge' x 1"
  both_block "git -c alias.x='pr' -c alias.y='!gh' y pr merge 1"
  both_block "git -c alias.x='!sh -c' x 'gh pr merge 1'"
  guard_passes "git -c alias.st='status -sb' st"
  guard_passes "git config alias.lg 'log --oneline'"
  guard_passes "git -c alias.lg='!git log --oneline' lg -5"
  guard_passes "git config alias.v '!gh pr view'"
  # El hook completo también mira la rama del directorio de trabajo (bloquea un git no
  # reconocido sobre main): se ejecuta desde un repo propio en una rama de agente para que
  # el veredicto no dependa de la rama del checkout (en CI es main).
  local abs repo="$BATS_TEST_TMPDIR/rama-agente"
  abs="$(pwd)/$SCRIPT"
  git init -q -b agent/prueba-alias "$repo"
  run bash -c 'cd "$3" && jq -nc --arg c "$1" "{tool_name:\"Bash\",tool_input:{command:\$c}}" | bash "$2"' \
    _ "git -c alias.st='status -sb' st" "$abs" "$repo"
  [[ "$status" -eq 0 ]] || { echo "Falso positivo (rc=$status): $output" >&2; false; }
}

# HOLD pr1706-r3 P1-1: una expansión delante de la ruta puede ser una opción (-XPUT,
# --method=PUT, -f …): no ocupa el sitio del endpoint y la ruta visible se juzga como escritura.
@test "HOLD pr1706-r3 P1-1: gh api con una expansión antes de la ruta de fusión bloquea" {
  both_block 'M=-XPUT; gh api $M repos/o/r/pulls/1/merge'
  both_block 'gh api "$M" repos/o/r/pulls/1/merge'
  both_block 'gh api "$(printf -- -XPUT)" repos/o/r/pulls/1/merge'
  both_block 'gh api $(cat m.txt) repos/o/r/pulls/1/merge'
  both_block 'gh api repos/o/r/pulls/1/merge "$M"'
  both_block 'gh api "$M" repos/o/r/pulls/1/reviews'
  both_block 'gh api graphql "$F"'
  both_block 'gh api "$A" "$B"'
  guard_passes 'gh api "$URL"'
  guard_passes 'gh api "$URL" --jq .name'
  guard_passes 'gh api repos/o/r/issues "$F"'
  passes 'gh api "$URL"'
}

# HOLD pr1706-r3 P1-2: un alias guardado que deja abierta la orden entera (o gh api) se juzga
# también con argumentos testigo visibles; cada escritura en su propia orden.
@test "HOLD pr1706-r3 P1-2: alias de git que deja abierta la orden entera bloquea al escribirlo" {
  local v
  for v in '!gh api' '!env' '!sh -c' '!exec' '!command' '!sudo' '!nohup' '!timeout 5' \
           '!git' '!bash' '!eval' '!perl -e' '!node -e' '!python3 -c'; do
    both_block "git config alias.g '$v'"
  done
  both_block "git -c alias.g='!env' status"
  for v in '!gh pr view' '!gh pr list' '!gh pr checks' '!git log --oneline' '!gitk' '!echo' \
           'status -sb' 'log --oneline' 'commit --amend --no-edit' 'push --force-with-lease' \
           'reset HEAD --'; do
    guard_passes "git config alias.g '$v'"
  done
  passes "git config alias.g '!git log --oneline'"
}

# HOLD pr1706-r1 P2-1: la lista de la orden se parte con + o * (concatenación, desempaquetado).
@test "HOLD pr1706-r1 P2-1: intérpretes con la lista de gh concatenada o desempaquetada bloquean" {
  both_block "python3 -c \"import subprocess as s;s.run(['gh']+['pr','merge','1'])\""
  both_block "python3 -c \"import subprocess as s;s.run(['gh',*['pr','merge'],'1'])\""
  guard_passes "python3 -c \"print(2*3+1)\""
}

# HOLD pr1706-r1 P2-2: falso positivo; %20 en un nombre de fichero o una escritura a un host
# que no es GitHub no son ofuscación de la API de GitHub.
@test "HOLD pr1706-r1 P2-2: escrituras con %20 o a hosts ajenos a GitHub pasan" {
  guard_passes 'gh api -X PUT repos/o/r/contents/docs/a%20b.md -f message=x'
  guard_passes 'curl -X POST https://example.com/api//items'
  guard_passes 'curl -X POST https://example.com/api/items%20x'
  passes 'gh api -X PUT repos/o/r/contents/docs/a%20b.md -f message=x'
  both_block 'curl -X PUT https://example.com/repos/o/r/pulls/1/merg%65'
  both_block 'gh api -X PUT repos/o/r/pulls/1/merge%20'
}

# HOLD pr1706-r1b P1-1: una expansión sin comillas en gh api puede traer el método y la ruta
# a la vez; con el valor visible en la orden se juzga gh api <valor>, y una expansión delante
# de un sufijo visible de fusión o reseña ($P/merge) cuenta como escritura posible.
@test "HOLD pr1706-r1b P1-1: gh api con método y ruta dentro de una expansión bloquea" {
  both_block "M='-XPUT repos/o/r/pulls/1/merge'; gh api \$M"
  both_block 'M="-XPUT repos/o/r/pulls/1/merge"; gh api $M'
  both_block "P='-XPUT repos/o/r/pulls/1'; gh api \$P/merge"
  both_block "M='-XPUT repos/o/r/pulls/1/merge'; eval gh api \$M"
  both_block 'gh api $P/merge'
  both_block 'gh api "$P/reviews" -f event=APPROVE'
  guard_passes 'gh api "$URL"'
  guard_passes 'gh api repos/o/r/pulls/$N/merge'
  guard_passes "U='repos/o/r/pulls/1'; gh api \$U"
  passes 'gh api repos/o/r/pulls/$N/merge'
}

# HOLD pr1706-r1b P2-1: su y runuser ejecutan la orden de -c (o la que va tras -u USUARIO).
@test "HOLD pr1706-r1b P2-1: su -c y runuser con la fusión bloquean" {
  both_block "su -c 'gh pr merge 1'"
  both_block "su - root -c 'gh pr merge 1'"
  both_block "su -lc 'gh pr merge 1' root"
  both_block "su --command='gh pr merge 1'"
  both_block "su --session-command 'gh pr merge 1'"
  both_block "runuser -u root -- gh pr merge 1"
  both_block "runuser -l root -c 'gh pr merge 1'"
  both_block "git config alias.g '!su -c'"
  guard_passes "su -c 'gh pr view 1'"
  guard_passes "runuser -u root -- gh pr list"
}

# HOLD pr1706-r1b P2-2: los parámetros posicionales de un alias de función ($1, "$@") se juzgan
# sustituidos por testigos; solo bloquea si el alias los ejecuta. Las expansiones con nombre
# ($X) y las sustituciones siguen bloqueando (fail-closed).
@test "HOLD pr1706-r1b P2-2: alias de función con \$1 corriente pasa y el que lo ejecuta bloquea" {
  local v
  for v in '!f() { git log -n "$1"; }; f' '!f() { echo "$1"; }; f' \
           '!f() { gh pr view "$1"; }; f' '!f() { git commit -m "fix: $1"; }; f' \
           '!f() { git checkout -b "$1" && git push -u origin "$@"; }; f'; do
    guard_passes "git config alias.g '$v'"
  done
  passes "git config alias.g '!f() { gh pr view \"\$1\"; }; f'"
  for v in '!f() { eval "$1"; }; f' '!sh -c "$1" -' '!f() { gh "$@"; }; f' \
           '!f() { gh pr "$1" 1; }; f' '!f() { "$@"; }; f' '!f() { bash -c "$*"; }; f' \
           '!f() { gh api "$1"; }; f' '!f() { gh $X; }; f' '!f() { $(echo gh) pr merge; }; f' \
           '!f() { gh pr merge "${1}"; }; f'; do
    both_block "git config alias.g '$v'"
  done
}

# HOLD r3 P2-1: bordes y seguridad del propio hook (calidad SPEC-055).
@test "seguridad: el hook declara set -uo pipefail" {
  run grep -c 'set -uo pipefail' "$SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" -ge 1 ]
}

@test "edge: entrada empty al analizador pasa (rc 0)" {
  guard_passes ''
}

@test "edge: analizador nonexistent, el hook bloquea gh (fail-closed) y deja pasar ls" {
  local d="$BATS_TEST_TMPDIR/sin-analizador"
  mkdir -p "$d/.claude/hooks/lib"
  cp .claude/hooks/validate-bash-global.sh "$d/.claude/hooks/"
  cp .claude/hooks/lib/safe-env.sh "$d/.claude/hooks/lib/"
  run bash -c 'jq -nc --arg c "gh pr view 1" "{tool_name:\"Bash\",tool_input:{command:\$c}}" | CLAUDE_PROJECT_DIR="$1" bash "$1/.claude/hooks/validate-bash-global.sh"' _ "$d"
  [ "$status" -eq 2 ]
  # Debe bloquear por el analizador ausente, no porque al fixture le falte otra librería.
  [[ "$output" == *"analizador de fusiones no disponible"* ]]
  run bash -c 'jq -nc --arg c "ls -la" "{tool_name:\"Bash\",tool_input:{command:\$c}}" | CLAUDE_PROJECT_DIR="$1" bash "$1/.claude/hooks/validate-bash-global.sh"' _ "$d"
  [ "$status" -eq 0 ]
}

@test "edge: orden large (20 000 palabras) con la fusión al final bloquea" {
  local big
  big="echo $(printf 'a %.0s' $(seq 1 20000)); gh pr merge 1"
  guard_blocks "$big"
}

@test "py/redos: la detección de gh pr merge en texto es lineal y conserva los bloqueos" {
  # Cierra P2-1 de la r1: este bats sí lo elige la CI; el unittest solo existía en local.
  run python3 tests/python/test_merge_path_guard_redos.py
  echo "$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "invariante SE-488 R3: todo lo que main bloquea se bloquea" {
  run python3 tests/python/test_merge_path_guard_invariant.py
  echo "$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}
