#!/usr/bin/env bats
# SE-354: en solo lectura solo pasan las consultas de la lista; todo lo demás se bloquea.
# Los casos se ejecutan en un directorio temporal; ni el hook ni el juez ejecutan la orden.
# Ref: docs/specs/SE-354-readonly-permission-mode.spec.md
SCRIPT="scripts/lib/readonly_command_judge.py"

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOK="$ROOT/.claude/hooks/permission-mode-gate.sh"
  JUDGE="$ROOT/$SCRIPT"
  cd "$BATS_TEST_TMPDIR"
}

teardown() { cd "$ROOT" || return 1; }

veredicto() { # modo orden → exit del hook
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$2" \
    | SAVIA_PERMISSION_MODE="$1" bash "$HOOK" >/dev/null 2>&1
}

juez() { printf '%s' "$1" | python3 -I "$JUDGE"; }

todas() { # exit-esperado modo orden...
  local want="$1" mode="$2" c rc bad=0
  shift 2
  for c in "$@"; do
    rc=0; veredicto "$mode" "$c" || rc=$?
    [[ $rc -eq $want ]] || { printf 'exit %s (esperado %s): %q\n' "$rc" "$want" "$c"; bad=1; }
  done
  return $bad
}

# «bloquea» exige además que el hook completo salga con 2: el juez es la única barrera.
juzga() { # «pasa»|«bloquea» orden...
  local want="$1" c rc bad=0
  shift
  for c in "$@"; do
    rc=0; juez "$c" >/dev/null 2>&1 || rc=$?
    if [[ $want == bloquea ]]; then
      [[ $rc -eq 3 || $rc -eq 4 ]] || { printf 'exit %s (debía bloquear): %q\n' "$rc" "$c"; bad=1; }
      rc=0; veredicto read-only "$c" || rc=$?
      [[ $rc -eq 2 ]] || { printf 'hook exit %s (debía bloquear): %q\n' "$rc" "$c"; bad=1; }
    else
      [[ $rc -eq 0 ]] || { printf 'exit %s (debía pasar): %q\n' "$rc" "$c"; bad=1; }
    fi
  done
  return $bad
}

# ── Consultas legítimas habituales ───────────────────────────────────────────

@test "pasan por el hook completo: consultas de git" {
  todas 0 read-only \
    'git status' 'git status --short --branch' 'git status --porcelain=v1 -uall' \
    'git log --oneline -20' 'git log -5 --stat' 'git log -n 3 --format="%h %s"' \
    'git log --since=2.days --author=ana --grep=fix -i' 'git log origin/main..HEAD --oneline' \
    'git diff' 'git diff --cached --stat' 'git diff main...HEAD --name-only' 'git diff HEAD~1 -U5 -- src' \
    'git show HEAD' 'git show HEAD:docs/a.md' 'git branch' 'git branch -a -vv' 'git branch --show-current' \
    'git branch --contains HEAD' 'git tag -l "v1*"' 'git remote -v' 'git remote get-url origin' \
    'git rev-parse --abbrev-ref HEAD' 'git rev-list --count main..HEAD' 'git ls-files -m' \
    'git ls-tree -r --name-only HEAD' 'git blame -L 1,20 a.py' \
    'git worktree list' 'git config --get user.name' \
    'git config --list --show-origin' 'git reflog -5' 'git describe --tags --always' \
    'git grep -n patron -- src' 'git cat-file -p HEAD' 'git -C /tmp/d --no-pager log -1' \
    'git check-ignore -v a.log' 'git shortlog -sn' 'git --version'
}

@test "pasan por el hook completo: ficheros y texto" {
  todas 0 read-only \
    'ls' 'ls -la docs' 'ls *.md' 'cat a.txt' 'cat "$HOME/a" "${PWD}/b"' 'head -50 a' 'tail -n 20 a' \
    'wc -l a b' 'grep -rn "def main" src' 'grep -E "a|b" a' "grep 'fin\$' a" 'rg -n foo src' \
    'rg -i -g "*.py" -A3 foo' 'rg --files' "find . -name '*.py' -type f" 'find docs -maxdepth 2 -mtime -7' \
    "sed -n '1,120p' a" 'sed -n 5p a' 'sort a | uniq -c | sort -rn' 'cut -d: -f1 a' 'tr a b < a' \
    'jq -r ".a[]" a.json' 'diff -u a b' 'stat a' 'du -sh docs' 'df -h' 'file a' 'tree -L 2' \
    'sha256sum a' 'date +%Y%m%d' 'date -u -d yesterday +%F' 'which git' 'pwd' 'echo hola' \
    'test -f a && cat a' '[ -d docs ] || echo falta' 'python3 --version' 'ps aux'
}

@test "pasan por el hook completo: GitHub en consulta" {
  todas 0 read-only \
    'gh pr view 12' 'gh pr view 12 --json title,state -q .state' 'gh pr list --state open -L 20' \
    'gh pr diff 12 --name-only' 'gh pr checks 12' 'gh pr status' 'gh issue view 3 --comments' \
    'gh issue list --label bug' 'gh run list --limit 5 --branch main' 'gh run view 9 --log-failed' \
    'gh repo view --json defaultBranchRef' 'gh release list' 'gh workflow list' 'gh search prs foo' \
    'gh auth status' 'gh --version'
}

@test "pasan por el hook completo: órdenes compuestas y redirecciones inocuas" {
  todas 0 read-only \
    'git status && git diff' 'git log --oneline | head -5' 'ls -la; cat a | grep x | wc -l' \
    'rg -n foo src || echo nada' 'ls 2>/dev/null; git status 2>&1' 'cat a >/dev/null' \
    'cd docs && ls' '(cd docs && git status)' 'git log --format="%h > %s" -3' 'ls # rm x' \
    $'git status\ngit diff --stat' $'gh pr list \\\n  --state open' \
    'grep x <<< "git push"' 'git log @{u}..HEAD'
}

@test "pasan también por el hook completo" {
  todas 0 read-only \
    'git status' 'git log --oneline -5' 'git diff main...HEAD | wc -l' 'git show HEAD:a' 'ls -la' \
    'cat a | grep x' 'rg -n foo src' 'gh pr view 12' "find . -name '*.py'" 'cd d && git status'
}

@test "pasan por el hook completo: consultas que el filtro por líneas rechazaba" {
  local consultas=(
    'git merge-base HEAD origin/main' 'git stash list' 'git stash show -p' 'git stash show stash@{0}'
    'gh pr view 12 2>/dev/null | head' 'uniq a1 2>/dev/null'
    "echo 'a > b'" "git -C . log --format='%h > %s' -1" 'gh pr list --search install'
  )
  juzga pasa "${consultas[@]}"
  todas 0 read-only "${consultas[@]}"
}

# ── Huecos de la revisión r1 ─────────────────────────────────────────────────

@test "bloquean (block): «((» es aritmética y ejecuta lo que hay entre comillas simples" {
  todas 2 read-only \
    "((echo '\$(touch PWN)'))" "git status; ((echo '\$(touch PWN)'))" "ls && ((echo '\$(touch PWN)'))" \
    "((test '\$(touch PWN)'))" "ls | ((echo '\$(touch PWN)'))" "(((echo '\$(touch PWN)')))" \
    "((ls))" $'(\\\n(ls))'
}

@test "pasan: paréntesis de agrupación separados" {
  todas 0 read-only '( (ls) )' '(ls) && (pwd)' 'grep "((x))" a' "echo '((1))'"
}

@test "bloquean (block): un comodín o una variable sin comillas cambian cuántos argumentos hay" {
  todas 2 read-only \
    'uniq a*' 'uniq a?' 'uniq ./*' 'uniq $PWD/a*' 'ls; uniq -c a*' 'uniq a[12]' \
    'uniq $PWD/a' 'uniq ${HOME}' \
    'date -d x*' 'date -r ./a*' 'date -u -d a?' \
    'git -C a* log' 'git -C ./d? status' 'git reflog exp* --all' 'git reflog delet? HEAD@{0}'
}

@test "pasan: comodines y variables donde no cambian lo que se hace" {
  todas 0 read-only 'uniq "a*"' "uniq -c 'a?'" 'uniq "$PWD/a"' 'date "+%Y?"' 'git log -- src/*.py' \
    'git -C "$PWD/d" status' 'ls $PWD/a*'
}

@test "bloquean (block): tree con -L, -I o -P agrupadas lee la letra siguiente como opción" {
  todas 2 read-only 'tree -Lo 2 F' 'tree -L2o F' 'tree -Po x F' 'tree -Io x F' 'tree -aL 2' 'tree -P x -o F'
}

@test "pasan: tree con -L, -I y -P sueltas" {
  todas 0 read-only 'tree -L 2' 'tree -L2 -a' "tree -I 'node_modules|x' -L 1" "tree -P '*.py'"
}

@test "bloquean (block): un número que bash no toma por descriptor es un argumento" {
  todas 2 read-only 'uniq a1 ²>/dev/null' 'git status; uniq a1 ²>/dev/null' \
    'uniq a1 99999999999999999999999>/dev/null' 'uniq a1 ١>/dev/null'
  juzga bloquea 'uniq a1 ²>/dev/null' 'uniq a1 99999999999999999999999>/dev/null' 'uniq a1 ١>/dev/null'
  juzga pasa 'uniq a1 2>/dev/null' 'ls 10>/dev/null'
  todas 0 read-only 'ls 10>/dev/null'
}

# ── Huecos de la revisión r2 ─────────────────────────────────────────────────

@test "bloquean (block): tras >& solo son descriptor una a tres cifras ASCII; lo demás es un fichero" {
  local forma=('echo hola >&١' 'echo hola >&２' 'git status >&٣' 'cat a2 >&١' 'echo hola >& ١-' 'ls; cat a <&١')
  todas 2 read-only "${forma[@]}"
  juzga bloquea "${forma[@]}" 'echo hola >&1234'
  juzga pasa 'git status 2>&1' 'ls >&2' 'ls >&-' 'ls 2>&1-'
}

@test "bloquean (block): un número de cuatro o más cifras pegado a una redirección no se interpreta" {
  local forma=(
    'git -C 1000<x log commit -aC HEAD' 'git -C 1000<x log checkout k' 'git -C 1000<x log branch nueva'
    'git -C 1000<x log tag v9' 'git -C 1000<<<a log commit -m x' 'git -C 1000>&1 log commit -m x'
    'git -C 0100<x log commit -m x' 'git status; git -C 1000>/dev/null log commit -m x'
  )
  todas 2 read-only "${forma[@]}"
  juzga bloquea "${forma[@]}"
  juzga pasa 'git -C "1000"<x log' 'git -C d 100<x log' 'git -C 1000 log'
}

@test "bloquean (block): &> no admite descriptor, el número de delante es un argumento" {
  local forma=(
    'cat a1; uniq a1 2&>/dev/null' 'cat a1; uniq a1 3&>>/dev/null' 'ls; git -C 2&>/dev/null commit log -m x'
  )
  todas 2 read-only "${forma[@]}"
  juzga bloquea "${forma[@]}" 'uniq a1 2&>/dev/null'
  juzga pasa 'ls 2&>/dev/null' 'ls &>/dev/null' 'uniq a1 2>/dev/null' 'git -C 2&>/dev/null log'
  todas 0 read-only 'ls 2&>/dev/null'
}

# ── Lo que se bloquea ────────────────────────────────────────────────────────

@test "bloquean (block): órdenes fuera de la lista" {
  juzga bloquea \
    'rm x' 'mv a b' 'cp a b' 'touch f' 'mkdir d' 'chmod +x a' 'ln -s a b' 'tee f' 'dd if=a of=b' \
    'truncate -s 0 a' 'awk "{print}" a' 'python3 a.py' 'python3 -c "print(1)"' 'node -e 1' 'bash a.sh' \
    'bash -n a.sh' 'sh -c ls' './a.sh' '/bin/ls' 'make' 'npm install' 'pip install x' 'curl -s u' \
    'wget u' 'tar -xf a' 'kill 1' 'busybox rm a' 'trap "rm a" EXIT' 'export A=1' 'printf -v a x' \
    'read a' 'less a' 'open a' 'apply_patch x'
}

@test "bloquean (block): opciones que escriben o ejecutan en una consulta" {
  juzga bloquea \
    'find . -delete' 'find . -exec rm {} ;' 'find . -ok rm {} +' 'find . -fprint f' 'find . -fls f' \
    'sort -o f a' 'sort -ro f a' 'sort --output=f a' 'sort --compress-prog=x a' 'uniq a b' \
    'sed -i s/a/b/ a' "sed -n 'w f' a" "sed -n '1e id' a" 'sed s/a/b/ a' 'sed -n -i 1p a' \
    'rg --pre x foo' 'rg --hostname-bin x foo' 'rg -z foo' 'tree -o f' 'tree -R -H .' 'file -C -m a' \
    'date -s 2020-01-01' 'date 010100002020' 'test -v a' 'find . *' 'sort *' 'find . -name x -o -delete'
}

@test "bloquean: git que modifica, se configura o llama programas" {
  juzga bloquea \
    'git push' 'git commit -m x' 'git merge x' 'git fetch' 'git pull' 'git checkout main' 'git switch x' \
    'git reset --hard' 'git restore a' 'git clean -fd' 'git stash' 'git stash pop' 'git add a' 'git rm a' \
    'git branch nueva' 'git branch -D x' 'git tag v1' 'git tag -d v1' 'git remote add o u' \
    'git config user.name x' 'git config --unset a.b' 'git worktree add d' 'git reflog expire --all' \
    'git log --output=f' 'git diff --output f' 'git diff --ext-diff' 'git show --textconv' \
    'git log --show-signature' 'git grep -O x' 'git grep --open-files-in-pager=x y' \
    'git -c core.pager=x log' 'git -c alias.s=!x s' 'git --config-env=core.pager=X log' \
    'git --exec-path=d log' 'git --git-dir=d log' 'git -p log' 'git log --outp=f' 'git st' \
    'git update-ref a b' 'git ls-remote ext::x' 'git cat-file --filters HEAD:a'
}

@test "bloquean: GitHub que escribe o abre programas" {
  juzga bloquea \
    'gh pr create' 'gh pr merge 1' 'gh pr comment 1 -b x' 'gh pr checkout 1' 'gh pr view 1 --web' \
    'gh pr view 1 -w' 'gh pr list -cw' 'gh issue close 1' 'gh run rerun 1' 'gh run download 1' \
    'gh api repos/a/b' 'gh auth status --show-token' 'gh auth token' 'gh alias set a b' \
    'gh extension install x' 'gh repo clone a/b'
}

@test "bloquean (block): redirecciones a fichero" {
  juzga bloquea \
    'git log > f' 'cat a >> f' 'git diff &> f' 'ls >| f' 'git status 2> f' 'git log >& f' \
    'cat a <> f' $'cat <<\'EOF\'\nx\nEOF' 'ls > "$HOME/f"' 'ls >/dev/null >f' 'cat < /dev/tcp/h/80' 'ls {v}>/dev/null' \
    "grep '[[' a; git log > f" "echo '[[' ; git log > f" 'echo [[ ; git log > f' "ls '[[' > f"
}

@test "bloquean: sustituciones, variables, asignaciones y expansiones" {
  juzga bloquea \
    'echo $(git log -1)' 'ls `ls`' 'cat "$(ls)"' 'diff <(ls) y' 'cat >(ls)' 'echo $((1+1))' \
    'echo ${V:-a}' 'echo "$V"' '$CMD x' 'git $SUB' 'sort $OPTS a' 'ls; X=1' 'PAGER=x git log' \
    'GIT_EXTERNAL_DIFF=x git diff' 'PATH=. ls' $'sort $\'\\x2do\' f a' 'sort $"-o" f a' \
    'sort {-o,f} a' 'find . {-delete,-print}' $'echo $\\\n(rm x)' '((1<<2))'
}

@test "bloquean: envoltorios, intérpretes, funciones y estructuras de control" {
  juzga bloquea \
    'sudo ls' 'env ls' 'env' 'command ls' 'builtin cd d' 'exec ls' 'nohup ls' 'setsid ls' 'time ls' \
    'timeout 5 ls' 'nice ls' 'ionice ls' 'stdbuf -oL cat a' 'flock l ls' 'ls | xargs rm' \
    'eval ls' 'source a' '. a' 'alias ls=rm' 'function g { ls; }' 'ls() { rm a; }; ls' \
    'ls () (rm a)' 'for f in a; do cat a; done' 'if ls; then rm a; fi' 'while true; do ls; done' \
    '{ ls; }' '! ls' '[[ -f a ]]' 'case a in a) ls;; esac' 'coproc ls' 'ls &'
}

@test "bloquean (block): formas que bash o git leen de otra manera" {
  juzga bloquea \
    "find . {'}',-delete}" "sort {'}',-o} a" 'echo {a"}",b}' 'sort $é-o f a' 'sort $HOMEé a' \
    'uniq - f' 'uniq -- a -c' 'git config a.b --get' 'git config a.b -l' 'git config --global a.b --list' \
    'git tag --format --list v9' 'git branch --format -l nueva' 'git branch --sort --list nueva' \
    'git reflog --all expire' 'git reflog -n1 delete'
}

# Casos de las revisiones anteriores de esta pieza: siguen bloqueados.
@test "bloquean: casos de las revisiones anteriores" {
  todas 2 read-only \
    'git log -1; rm -f x' 'git status && mv a b' 'git diff || git commit -m x' \
    'git log | tee y && cp a b' 'git status & rm x' 'ls; git push origin x' 'cat a |& rm x' \
    $'git status\nrm x' 'mv a b # git status' '(git status; rm x)' '{ git log; mv a b; }' \
    'git log -1 ${V:-$(rm x)}' 'bash -c "git status; rm x"' 'eval "git status; rm x"' \
    'git status; sudo rm x' 'ls; env A=1 mv a b' 'ls | xargs rm' 'git log -1; /bin/rm x' \
    'if git status; then rm x; fi' 'git status; git -C d commit -m x' 'ls; flock l -c "rm x"' \
    $'bash <<EOF\ngit status; rm x\nEOF' 'git status; time -p rm a' 'git status; time { rm a; }' \
    'git status; function g() { rm a; }; g' 'git status; coproc N { rm a; }; wait' \
    "bash +n -c 'rm a'" "bash -n -i -c 'rm a'" "bash --rcfile /dev/stdin -i -c ls <<< 'rm a'" \
    "bash /dev/stdin <<< 'rm a'" "echo 'rm a' | source /dev/stdin" "echo 'rm a' | (bash)" \
    "env -S'rm a'" "env --split-string='rm a'" 'ls; /usr/bin/time -o f ls' 'ls; sudo -e f' \
    'git status "sin cerrar' 'eval "$X"' 'echo u | bash' $'echo $\'a\\\'b\'; rm x; echo \''
}

@test "bloquean (empty, invalid): entrada vacía, rota o que bash leería de otra forma" {
  juzga bloquea '' '   ' '# solo comentario' 'ls "a' "ls 'a" 'ls \' $'cat <<EOF\nsin fin' \
    $'cat <<EOF\nEO\\\nF\nrm x\nEOF' $'cat <<EOF\n$(rm x)\nEOF' $'ls a\x01' $'l\\\ns'
}

@test "el mensaje dice qué parte no vale y qué usar en su lugar" {
  run juez 'git status; touch f'
  [ "$status" -eq 3 ]
  [[ "$output" == *"«touch f»"* ]]
  [[ "$output" == *"Usa "* ]]
  run juez 'find . -delete'
  [[ "$output" == *"-delete"* ]]
  run juez 'echo $(date)'
  [ "$status" -eq 4 ]
  [[ "$output" == *"Escribe "* ]]
  [[ "$output" != *"SAVIA_PERMISSION_MODE"* && "$output" != *"full"* ]]
  run bash -c 'printf %s "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls; \$CMD\"}}" | SAVIA_PERMISSION_MODE=read-only bash "$0"' "$HOOK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"SE-354"*"no se puede analizar"* ]]
}

@test "tiempo (large): una orden muy larga no dispara el coste del análisis" {
  # Margen amplio: en coste lineal tarda segundos; en cuadrático, minutos.
  local forma
  for forma in '"ls " + "a" * 3145728' '"ls " + "a " * 1048576' '"ls; " * 100000' '"cat " + chr(34) + "x" * 3145728 + chr(34)'; do
    run bash -c 'python3 -c "print($1)" | timeout 60 python3 -I "$0"' "$JUDGE" "$forma"
    echo "$forma → $status"
    [ "$status" -eq 0 ]
  done
}

@test "el hook declara set -uo pipefail y el juez no ejecuta nada" {
  grep -q '^set -uo pipefail' "$HOOK"
  run grep -nE 'subprocess|os\.system|os\.popen|eval\(|exec\(' "$JUDGE"
  [ "$status" -eq 1 ]
}

@test "unidad: troceado, redirecciones y reglas de git y gh por separado" {
  run python3 -I - "$JUDGE" <<'PY'
import runpy, sys
j = runpy.run_path(sys.argv[1])
texts = lambda line: [t[1] for t in j["tokens_of"](line)]
assert texts("ls a'b'\"c\" | wc") == ["ls", "abc", "|", "wc"]
assert texts("ls 2>/dev/null") == ["ls", ">", "/dev/null"]
assert texts('cat "$HOME/x" ${PWD} "\\$HOME"') == ["cat", "/HOME/x", "/PWD", "$HOME"]
words = lambda line: [("word", x, "*" in x) for x in line.split()]

def code(call, *args):
    try:
        call(*args)
    except j["Denied"] as e:
        return e.code
    return 0

assert code(j["redirect"], ">", "/dev/null") == 0
assert code(j["redirect"], ">", "f") == 3
assert code(j["no_glob"], "find", words("*")) == 3
assert code(j["git"], words("status -s"), "s") == 0
assert code(j["git"], words("add a"), "s") == 3
assert code(j["gh"], words("pr view 1"), "s") == 0
assert code(j["gh"], words("pr merge 1"), "s") == 3
assert code(j["judge_order"], words("sort -o f")) == 3
assert code(j["judge"], "echo $(ls)") == 4
assert str(j["outside"]("x y")).startswith("«x y»")
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "full: nada cambia" {
  todas 0 full 'git log -1; rm -f x' 'git log > f' '$CMD x' 'git status "sin cerrar' 'touch f'
}

@test "bloquean (block): las formas que cubría el filtro por líneas, sin él" {
  todas 2 read-only \
    'git push' 'git commit -m x' 'git merge x' 'git rebase main' 'git reset --hard' 'git checkout .' \
    'git clean -fd' 'git stash' 'git stash push' 'git stash pop' 'git stash apply' 'git stash drop' \
    'git stash clear' 'git stash branch r' 'git stash -u' 'git -C d stash' 'rm x' 'mv a b' 'cp a b' \
    'install a b' 'npm i x' 'npm install' 'pip install x' 'apt-get install x' 'apply_patch x' \
    'echo a > f' 'echo a>f' $'git status\nrm x' $'git stash list\ngit stash' 'git stash list > f' \
    'git merge-base HEAD main > f' 'gh pr view 12 2>/dev/null | tee f' "echo 'a > b' > f"
}

# copia → hooks en un árbol aparte, sin analizador; un juez falso se escribe en $FALSO.
copia() {
  mkdir -p "$BATS_TEST_TMPDIR/copia/.claude" "$BATS_TEST_TMPDIR/copia/scripts/lib"
  cp -r "$ROOT/.claude/hooks" "$BATS_TEST_TMPDIR/copia/.claude/hooks"
  HOOK="$BATS_TEST_TMPDIR/copia/.claude/hooks/permission-mode-gate.sh"
  FALSO="$BATS_TEST_TMPDIR/copia/$SCRIPT"
}

@test "solo lectura (block): sin el analizador, bloquea" {
  copia
  todas 2 read-only 'git status'
}

@test "solo lectura (block, invalid): un analizador que falla o sale con un código raro bloquea" {
  local cuerpo
  copia
  for cuerpo in 'def (' 'raise RuntimeError("x")' 'raise SystemExit(1)' 'raise SystemExit(2)' \
    'raise SystemExit(4)' 'raise SystemExit(5)' 'raise SystemExit(255)' \
    'import os; os.kill(os.getpid(), 9)' 'import os; os.kill(os.getpid(), 15)' \
    'print("ok"); raise SystemExit(7)'; do
    printf '%s\n' "$cuerpo" > "$FALSO"
    echo "juez: $cuerpo"
    todas 2 read-only 'git status'
  done
  rm "$FALSO" && mkdir "$FALSO"
  todas 2 read-only 'git status'
}

# ── Testigo de aprobación (r3 P2-1): salir con 0 no basta ────────────────────

@test "el juez escribe el testigo CONSULTA al aprobar, y solo entonces" {
  run juez 'git status && ls -la'
  [ "$status" -eq 0 ]
  [ "$output" = "CONSULTA" ]
  run juez 'rm x'
  [ "$status" -eq 3 ]
  [ "$output" != "CONSULTA" ]
  run juez 'echo $(date)'
  [ "$status" -eq 4 ]
  [ "$output" != "CONSULTA" ]
}

@test "solo lectura (block, empty): un analizador vacío o cortado bloquea" {
  local corte
  copia
  : > "$FALSO"
  todas 2 read-only 'rm x' 'git push' 'git status'
  # El juez real cortado justo antes de cada bloque: sale con 0 sin haber juzgado.
  for corte in '^class Denied' '^def tokens_of' '^class Options' '^def judge_order' '^def main' \
    '^if __name__' '^    sys.exit\(main'; do
    awk -v re="$corte" '$0 ~ re { exit } { print }' "$JUDGE" > "$FALSO"
    [ -s "$FALSO" ] && ! cmp -s "$FALSO" "$JUDGE"
    echo "cortado antes de: $corte"
    todas 2 read-only 'rm x' 'git status'
  done
}

@test "solo lectura (block, invalid): salir con 0 sin el testigo exacto bloquea" {
  local cuerpo
  copia
  for cuerpo in 'pass' 'raise SystemExit(0)' 'print()' 'print("ok")' 'print("consulta")' \
    'print("CONSULTA x")' 'print("aviso"); print("CONSULTA")' 'print("CONSULTA"); print("aviso")' \
    'import sys; sys.stderr.write("CONSULTA")'; do
    printf '%s\n' "$cuerpo" > "$FALSO"
    echo "juez: $cuerpo"
    todas 2 read-only 'git status' 'rm x'
  done
}

@test "solo lectura: la copia del juez entero deja pasar la consulta y bloquea la escritura" {
  copia
  cp "$JUDGE" "$FALSO"
  todas 0 read-only 'git status'
  todas 2 read-only 'rm x'
}

@test "solo lectura (block): un analizador que tarda más que el plazo bloquea" {
  copia
  printf 'import time\ntime.sleep(30)\n' > "$FALSO"
  run bash -c 'printf %s "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls\"}}" | SAVIA_PERMISSION_MODE=read-only bash "$0"' "$HOOK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"4 s"* ]]
}

@test "solo lectura (block): las herramientas de escritura bloquean y en full pasan" {
  local tool json
  for tool in Write Edit MultiEdit NotebookEdit apply_patch create_file modify_file; do
    json="{\"tool_name\":\"$tool\",\"tool_input\":{\"file_path\":\"a\"}}"
    run env SAVIA_PERMISSION_MODE=read-only bash "$HOOK" <<< "$json"
    echo "$tool read-only → $status"
    [ "$status" -eq 2 ]
    run env SAVIA_PERMISSION_MODE=full bash "$HOOK" <<< "$json"
    echo "$tool full → $status"
    [ "$status" -eq 0 ]
  done
}

@test "la ruta registrada en settings encuentra el analizador" {
  HOOK="$ROOT/.opencode/hooks/permission-mode-gate.sh"
  todas 0 read-only 'git status'
  todas 2 read-only 'touch f'
}

@test "el registro envía al hook todas las herramientas de edición" {
  run python3 - "$ROOT/.claude/settings.json" <<'EOF'
import json, sys
for grupo in json.load(open(sys.argv[1]))["hooks"]["PreToolUse"]:
    if any("permission-mode-gate.sh" in h.get("command", "") for h in grupo["hooks"]):
        nombres = grupo["matcher"].split("|")
        assert {"Bash", "Edit", "Write", "MultiEdit", "NotebookEdit"} <= set(nombres), nombres
        break
else:
    raise SystemExit("hook sin registrar")
EOF
  echo "$output"
  [ "$status" -eq 0 ]
}
