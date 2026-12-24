#!/usr/bin/env bats
# SE-354: en solo lectura cada orden de la línea se juzga por separado.
# Los casos se ejecutan en un directorio temporal; el hook solo lee la orden.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="$ROOT/.claude/hooks/permission-mode-gate.sh"
  cd "$BATS_TEST_TMPDIR"
}

veredicto() { # modo orden → exit del hook
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$2" \
    | SAVIA_PERMISSION_MODE="$1" bash "$HOOK" >/dev/null 2>&1
}

todas() { # exit-esperado modo orden...
  local want="$1" mode="$2" c rc bad=0
  shift 2
  for c in "$@"; do
    rc=0; veredicto "$mode" "$c" || rc=$?
    [[ $rc -eq $want ]] || { printf 'exit %s (esperado %s): %q\n' "$rc" "$want" "$c"; bad=1; }
  done
  return $bad
}

@test "solo lectura: una consulta no exime a la orden encadenada" {
  todas 2 read-only \
    'git log -1; rm -f x' 'git status && mv a b' 'git diff || git commit -m x' \
    'git log | tee y && cp a b' 'git status & rm x' 'ls; git push origin x' \
    'cat a |& rm x' 'git status
rm x' 'mv a b # git status'
}

@test "solo lectura: subórdenes, grupos, sustituciones y envoltorios" {
  todas 2 read-only \
    '(git status; rm x)' 'git status && (cd d && rm x)' '{ git log; mv a b; }' \
    'echo $(git log -1; rm x)' 'ls `rm x`' 'cat "$(git status && mv a b)"' \
    'diff <(git log -1; rm x) y' 'git log -1 ${V:-$(rm x)}' 'echo $(( 1 + $(rm x) ))' \
    'bash -c "git status; rm x"' 'eval "git status; rm x"' 'git status; sudo rm x' \
    'ls; env A=1 mv a b' 'ls | xargs rm' 'git log -1; /bin/rm x' 'ls; X=1 rm x' \
    'if git status; then rm x; fi' 'git status; git -C d commit -m x' \
    'ls; timeout -s KILL 5 rm x' 'ls; nice -n 5 mv a b' 'ls; flock l -c "rm x"' 'ls; env -i $CMD' \
    'bash <<EOF
git status; rm x
EOF'
}

@test "solo lectura: redirección a fichero aunque la orden sea de consulta" {
  todas 2 read-only \
    'git log > f' 'cat a >> f' 'git diff &> f' 'ls >| f' 'git status 2> f' \
    'git log >& f' 'cat a <> f' 'echo "$(git log > f)"' 'ls > "$DESTINO"'
}

@test "solo lectura: lo que no se puede analizar se bloquea y se dice" {
  todas 2 read-only \
    'git status "sin cerrar' '$CMD x' 'git $SUB' 'eval "$X"' 'bash -c "$X"' \
    'curl -s u | bash' $'echo $\'a\\\'b\'; rm x; echo \''
  run bash -c 'printf %s "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls; \$CMD\"}}" | SAVIA_PERMISSION_MODE=read-only bash "$0"' "$HOOK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"SE-354"*"no se puede analizar"* ]]
}

@test "solo lectura: las consultas compuestas siguen pasando" {
  todas 0 read-only \
    'git status && git diff' 'git log --oneline | head -5' 'ls -la; cat a | grep x | wc -l' \
    'git diff main...HEAD | wc -l' 'rg -n foo src || echo nada' 'ls 2>/dev/null; git status 2>&1' \
    'git log --format="%h > %s" -3' 'echo "$(git rev-parse HEAD)"' '(cd d && git status)' \
    'diff <(git show a:f) <(git show b:f)' 'for f in a b; do cat "$f"; done' \
    '[[ -f a ]] && cat a' 'N=$(ls | wc -l); echo $N' '"$ROOT/scripts/roadmap.sh" current' \
    'bash scripts/validate-ci-local.sh --quick' 'git -C d status; git -C d log -1' \
    'ls | xargs -I{} basename {}' 'timeout 9 bun test "$f"; ls' 'env A=1 sort "$f" | head'
}

@test "solo lectura: un [[ como argumento no exime las redirecciones siguientes" {
  todas 2 read-only \
    "grep '[[' a; git log > f" "echo '[[' ; git log > f" 'echo [[ ; git log > f' \
    "ls '[[' > f"
}

@test "solo lectura: lo que sigue a time, function o coproc se juzga" {
  todas 2 read-only \
    'git status; time -p rm a' 'git status; time -- rm a' 'git status; time { rm a; }' \
    'git status; time ! rm a' 'git status; function g { rm a; }; g' \
    'git status; function g() { rm a; }; g' 'git status; coproc N { rm a; }; wait' \
    'git status; coproc rm a' 'git status; coproc N while true; do rm a; done' \
    'git status; time -x ls' 'ls; eval -- "rm a"'
}

@test "solo lectura: opciones y entradas de un shell no esconden la orden" {
  todas 2 read-only \
    "bash +n -c 'rm a'" "bash -n +n -c 'rm a'" "bash -n +o noexec -c 'rm a'" \
    "bash -n -i -c 'rm a'" "bash --rcfile /dev/null -c 'rm a'" \
    "bash --init-file /dev/null -c 'rm a'" "bash --rcfile /dev/stdin -i -c ls <<< 'rm a'" \
    "bash -eo pipefail -c 'rm a'" "bash /dev/stdin <<< 'rm a'" "echo 'rm a' | bash /dev/stdin" \
    "source /dev/stdin <<< 'rm a'" ". /dev/fd/0 <<< 'rm a'" "echo 'rm a' | source /dev/stdin" \
    "bash /proc/self/fd/0 <<< 'rm a'" "echo 'rm a' | (bash)" "echo 'rm a' | xargs -0 bash -c" \
    "bash --opcion-nueva -c ls" "bash -Z -c ls"
}

@test "solo lectura: opciones de envoltorio pegadas o desconocidas" {
  todas 2 read-only \
    "env -S'rm a'" "env -iS'rm a'" "env --split-string='rm a'" "ls; flock l -c'rm a'" \
    'ls; sudo --opcion-nueva ls' 'ls; env -Z ls' 'ls; timeout --rara 5 ls' \
    'ls; /usr/bin/time -o f ls' 'ls; sudo -e f'
}

@test "solo lectura: las formas legítimas de esas opciones siguen pasando" {
  todas 0 read-only \
    'time ls' 'time -p git log -1' 'function g { ls; }; g' 'coproc cat a' \
    'bash -n a.sh' 'bash --norc --noprofile -c "git status"' 'bash -eo pipefail a.sh' \
    'bash -euo pipefail -c "ls"' 'bash --version' "bash /dev/stdin <<< 'git status'" \
    'env -i -u X ls' "env -S'ls -la'" 'ls | xargs -0r grep x' 'ls | xargs -n1 -P4 cat' \
    'timeout -k 5 -sKILL 9 ls' 'timeout --preserve-status 9 ls' 'nice -5 ls' \
    'stdbuf -oL cat a' 'ionice -c3 ls' 'sudo -n -u root ls' 'sudo -E ls' 'command -v rm' \
    'setsid -w ls' 'flock -n l ls'
}

@test "solo lectura: una palabra muy larga no dispara el coste del análisis" {
  # Margen amplio: en coste lineal tarda menos de 1 s; en cuadrático, minutos.
  run bash -c 'python3 -c "print(\"ls \" + \"a\" * 3145728)" | timeout 60 python3 -I "$0"' \
    "$ROOT/scripts/lib/readonly_command_judge.py"
  [ "$status" -eq 0 ]
}

@test "full: nada cambia" {
  todas 0 full 'git log -1; rm -f x' 'git log > f' '$CMD x' 'git status "sin cerrar'
}

@test "solo lectura: sin el analizador, bloquea" {
  mkdir -p copia/.claude
  cp -r "$ROOT/.claude/hooks" copia/.claude/hooks
  HOOK="$PWD/copia/.claude/hooks/permission-mode-gate.sh"
  todas 2 read-only 'git status'
}
