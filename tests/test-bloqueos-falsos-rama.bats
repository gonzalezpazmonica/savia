#!/usr/bin/env bats
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
# Los subcomandos de git que no mueven HEAD ni crean commits (merge-tree, merge-file, patch-id) no son un
# cambio de rama ni un commit; las órdenes peligrosas con la misma forma siguen bloqueadas.
# Script bajo prueba: scripts/lib/git_op_targets.py (set -uo pipefail en los hooks que lo llaman).

SCRIPT=".claude/hooks/block-branch-switch-dirty.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.." || return 1
  ROOT="$(pwd -P)"
  export SAVIA_HOOK_PROFILE=standard
  export CLAUDE_PROJECT_DIR="$ROOT"
  T=$(mktemp -d "${BATS_TEST_TMPDIR}/rama-XXXXXX")
  G=(git -C "$T" -c user.email=t@example.invalid -c user.name=t)
  "${G[@]}" init -q -b main
  echo a > "$T/a.txt"
  "${G[@]}" add a.txt
  "${G[@]}" commit -qm inicio
  "${G[@]}" branch otra
  git -C "$T" config alias.co checkout
  echo sucio >> "$T/a.txt"
}

teardown() {
  rm -rf "$T"
  cd /
}

veredicto() {
  local hook="$1" cmd="$2"
  run bash "$ROOT/.claude/hooks/$hook" <<< "$(jq -n --arg c "$cmd" --arg d "$T" \
    '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')"
}

# block-commit-to-main bloquea con JSON y salida 0; los demás, con salida 2.
bloqueado() { [[ "$status" -eq 2 || "$output" == *'"decision": "block"'* ]]; }

# Cada argumento es una orden que el hook tiene que bloquear.
bloquea_todas() {
  local hook="$1" cmd fallos=0
  shift
  for cmd in "$@"; do
    veredicto "$hook" "$cmd"
    bloqueado || { echo "PASA (rc=$status): $cmd"; fallos=$((fallos + 1)); }
  done
  [[ "$fallos" -eq 0 ]]
}

pasa() {
  veredicto "$1" "$2"
  [[ "$status" -eq 0 ]] && ! bloqueado || { echo "rc=$status $output"; return 1; }
}

@test "merge-tree con árbol sucio no es un cambio de rama" {
  pasa block-branch-switch-dirty.sh "git -C $T merge-tree --write-tree --name-only main otra"
}

@test "merge-tree sin -C y encadenado con lecturas pasa" {
  pasa block-branch-switch-dirty.sh "cd $T && git merge-tree --write-tree main otra | head -5; git status --short"
}

@test "merge-file y patch-id no son un cambio de rama" {
  pasa block-branch-switch-dirty.sh "git merge-file -p a.txt a.txt a.txt"
  pasa block-branch-switch-dirty.sh "git show HEAD | git patch-id --stable"
}

@test "merge-tree en main no es un commit para los guards de rama" {
  pasa block-commit-to-main.sh "git -C $T merge-tree --write-tree main otra"
  pasa validate-bash-global.sh "git -C $T merge-tree --write-tree main otra"
}

@test "block: cambio de rama, las formas compuestas, envueltas e ilegibles siguen bloqueadas" {
  local m="git merge-tree main otra"
  bloquea_todas block-branch-switch-dirty.sh \
    "git switch otra" \
    "git checkout otra" \
    "git switch -c nueva" \
    "git checkout -b nueva" \
    "$m; git switch otra" \
    "$m && git checkout otra" \
    "$m || git switch otra" \
    "$m | git checkout otra" \
    "$m & git switch otra" \
    "$m"$'\n'"git checkout otra" \
    "git merge-tree main \$(git checkout otra)" \
    "git merge-tree main \`git switch otra\`" \
    "git merge-tree \"main otra; git checkout otra" \
    "$m 'sin cerrar; git switch otra" \
    "$m; sudo git checkout otra" \
    "$m; env git switch otra" \
    "echo otra | xargs git checkout" \
    "$m; bash -c 'git switch otra'" \
    "$m; eval 'git switch otra'" \
    "git -C $T merge-tree main otra && git -C $T switch otra" \
    "$m; git co otra" \
    "git mergetree main otra"
}

@test "block: commit en main, merge-tree delante no abre el paso a un commit ni a un add" {
  "${G[@]}" checkout -q main
  local m="git merge-tree main otra"
  local ordenes=(
    "git commit -m x"
    "$m; git commit -m x"
    "$m && git commit -m x"
    "$m || git commit -m x"
    "$m | git commit -F -"
    "$m & git commit -m x"
    "$m"$'\n'"git commit -m x"
    "git merge-tree main \$(git commit -m x)"
    "git merge-tree main \`git commit -m x\`"
    "git merge-tree \"main; git commit -m x"
    "$m; sudo git commit -m x"
    "$m; env git commit -m x"
    "echo x | xargs git commit -m"
    "$m; bash -c 'git commit -m x'"
    "$m; eval 'git commit -m x'"
    "git -C $T merge-tree main otra && git -C $T commit -m x"
    "$m; git -c alias.z=commit z -m x"
  )
  bloquea_todas block-commit-to-main.sh "${ordenes[@]}"
}

@test "block: validate-bash-global sigue bloqueando los commits no resolubles junto a merge-tree" {
  local m="git merge-tree main otra"
  bloquea_todas validate-bash-global.sh \
    "git merge-tree \"main; git commit -m x" \
    "$m; sudo git commit -m x" \
    "$m; env git commit -m x" \
    "echo x | xargs git commit -m" \
    "$m; bash -c 'git commit -m x'" \
    "$m; eval 'git commit -m x'" \
    "$m && sudo git add a.txt" \
    "$m || env git add a.txt" \
    "$m | xargs git add" \
    "$m"$'\n'"bash -c 'git add a.txt'" \
    "git merge-tree main \$(sudo git commit -m x)" \
    "$m; git --git-dir=/x commit -m x" \
    "$m; cd /no/existe && git commit -m x" \
    "$m; (git commit -m x)"
}

@test "block: nombre empty o subcomando inexistente: no se da por inocuo" {
  bloquea_todas block-branch-switch-dirty.sh "git merge-trees main otra" "git -C $T '' && git switch otra"
}

@test "git_op_targets: merge-tree no emite operación y el alias sí" {
  run bash -c "printf 'git merge-tree main otra' | python3 '$ROOT/scripts/lib/git_op_targets.py' --switch '$T'"
  [[ "$status" -eq 0 && -z "$output" ]]
  run bash -c "printf 'git co otra' | python3 '$ROOT/scripts/lib/git_op_targets.py' --switch '$T'"
  [[ "$output" == $'switch\t'* ]]
}

@test "empty: una orden vacía no bloquea" {
  pasa block-branch-switch-dirty.sh ""
}

@test "large boundary: un switch al final de una orden enorme de merge-tree se bloquea" {
  local largo="" i
  for i in $(seq 1 300); do largo+="git merge-tree main otra; "; done
  pasa block-branch-switch-dirty.sh "$largo"
  bloquea_todas block-branch-switch-dirty.sh "${largo}git switch otra"
}

@test "nonexistent: un destino de cambio de rama que no se puede resolver falla cerrado" {
  bloquea_todas block-branch-switch-dirty.sh "git -C \$NADA switch otra" "cd /no/existe && git switch otra"
}
