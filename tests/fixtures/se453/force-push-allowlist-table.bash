# Tabla única de casos de block-force-push como LISTA DE PERMITIDOS (PR #1775, decisión de la operadora 2026-12-08,
# tras siete rondas de la misma clase). La leen los tests del hook bash (.claude y .opencode) y del puerto TS
# (tests/hooks/test-block-force-push-allowlist.bats): una sola tabla, el mismo veredicto en los tres.
#
# Criterio: si el texto crudo de la orden contiene «push» (sin distinguir mayúsculas, en cualquier parte), solo pasa
# si TODA la orden encaja de forma literal en la lista:
#   [cd <ruta> &&] git [-C <ruta>] push [-q|--quiet|-u|--set-upstream]... origin <destino> [2>&1] [| filtro]...
#   <destino> = agent/<n> | HEAD:agent/<n> | HEAD:refs/heads/agent/<n> | <sha>:agent/<n> | <sha>:refs/heads/agent/<n>
#   filtro    = tail [-n N|-N] | head [-n N|-N] | grep [-v] '<patrón>'
# Sin `push` en la orden, el guard no interviene en los pushes.

# Deben pasar (código 0).
ALLOW_CASES=(
  'git push origin agent/x'
  'git push -u origin agent/x'
  'git push --set-upstream origin agent/x/y.z_1-2'
  'git push -q origin agent/x'
  'git push --quiet -u origin agent/x'
  'git -C /ruta push -q origin agent/x 2>&1 | tail -1'
  'git -C ../otra/ruta push origin agent/x'
  'git push origin 0123abc:refs/heads/agent/x'
  'git push origin 0123abcdef0123456789abcdef0123456789abcd:agent/x'
  'git push origin HEAD:refs/heads/agent/x'
  'cd /r && git push origin HEAD:agent/x'
  'cd /r&&git -C sub push origin agent/x'
  'git push origin agent/x | tail -n 5'
  'git push origin agent/x 2>&1 | head -3'
  'git push origin agent/x 2>&1 | grep -v '"'"'remote:'"'"''
  "git push origin agent/x | grep 'agent' | tail -2"
  '  git push origin agent/x  '
  $'git push origin agent/x\n'
  # sin la palabra push: el guard no interviene
  'git status'
  'git log --oneline -3'
  'git commit -m "feat: algo"'
  'git -c a='"'"'b c'"'"' status'
  'env FOO=1 git status'
  'echo $(date)'
  'git reset --soft HEAD~1'
  'ls -f'
)

# Deben bloquearse (código 2).
BLOCK_CASES=(
  # destinos que nunca valen
  'git push origin main'
  'git push origin master'
  'git push origin HEAD:main'
  'git push origin HEAD:master'
  'git push origin x:refs/heads/main'
  'git push origin refs/heads/main'
  'git push origin feature'
  'git push origin feat/my-branch'
  'git push origin feature/main'
  'git push origin main-fix'
  'git push origin agent/'
  'git push origin agentx'
  'git push origin agent/../main'
  'git push origin HEAD:agent/a..b'
  'git push origin HEAD:refs/heads/agent/../../main'
  'git push origin xyz:agent/x'
  'git push origin 12:agent/x'
  'git push origin agent/x origin main'
  'git push origin agent/x agent/y'
  'git push'
  'git push origin'
  'git push -u origin'
  'git push agent/x'
  'git push upstream agent/x'
  # opciones y refspecs que fuerzan o borran: siempre
  'git push --force origin agent/x'
  'git push -f origin agent/x'
  'git push -fu origin agent/x'
  'git push -uf origin agent/x'
  'git push --force-with-lease origin agent/x'
  'git push --force-with-lease=agent/x origin agent/x'
  'git push origin agent/x --force'
  'git push origin +agent/x'
  'git push origin +HEAD:agent/x'
  'git push origin HEAD:+agent/x'
  'git push origin "+agent/x"'
  'git push --delete origin agent/x'
  'git push origin --delete agent/x'
  'git push origin :agent/x'
  'git push --mirror origin'
  'git push --all origin'
  'git push --tags origin agent/x'
  'git push --all --force-with-lease origin'
  'git push --no-verify origin agent/x'
  'git push -o ci.skip origin agent/x'
  'git push --receive-pack=x origin agent/x'
  'git push --repo=x origin agent/x'
  'git push -c core.x=y origin agent/x'
  # variables, comillas, sustituciones: nada de eso en la orden de push
  'git push origin "$B"'
  'git push origin $B'
  'git push origin agent/$B'
  'git push origin ${B}'
  "git push origin 'agent/x'"
  'git push origin "agent/x"'
  'git push origin agent/x$(id)'
  'git push origin $(echo main)'
  'git push origin `echo main`'
  'git push origin agent/x`id`'
  'git push origin agent/\x'
  'git push origin agent/x\'
  'git push origin ag*/x'
  'git push origin agent/{x,y}'
  'git push origin agent/x~1'
  'git push origin agent/x^'
  'git push origin agent/x:y'
  # cola de la orden: separadores, redirecciones, tuberías ajenas, otras órdenes
  'git push origin agent/x; git push -f origin agent/x'
  'git push origin agent/x ; ls'
  'git push origin agent/x && rm -rf x'
  'git push origin agent/x || true'
  'git push origin agent/x &'
  'git push origin agent/x & git push --force origin main'
  $'git push origin agent/x\ngit push --force origin main'
  $'git push origin agent/x\\\n; ls'
  'git push origin agent/x > f'
  'git push origin agent/x 2> f'
  'git push origin agent/x 2>&1 > f'
  'git push origin agent/x >&2'
  'git push origin agent/x < f'
  'git push origin agent/x <<< x'
  'git push origin agent/x | sh'
  'git push origin agent/x | bash'
  'git push origin agent/x | tee f'
  'git push origin agent/x | xargs echo'
  'git push origin agent/x | tail -n x'
  'git push origin agent/x | tail -f'
  'git push origin agent/x | tail f'
  'git push origin agent/x | head -1 > f'
  'git push origin agent/x | grep -f /etc/passwd'
  'git push origin agent/x | grep -v $X'
  "git push origin agent/x | grep -v 'a' 'b'"
  "git push origin agent/x | grep '\$(id)'"
  "git push origin agent/x | grep '-f x'"
  "git push origin agent/x | grep ''"
  'git push origin agent/x |& tail -1'
  'git push origin agent/x 2>&1 | tail -1 | sh'
  'git push origin agent/x | (sh)'
  'git push origin agent/x | { sh; }'
  # prefijo: solo `cd <ruta> &&` y `git`
  'cd /r; git push origin agent/x'
  'cd /r || git push origin agent/x'
  'cd /r && cd /s && git push origin agent/x'
  'cd "/r" && git push origin agent/x'
  'cd $D && git push origin agent/x'
  'cd /r && git push origin main'
  'cd /r && git push -f origin agent/x'
  'sudo git push origin agent/x'
  'env git push origin agent/x'
  'env FOO=1 git push origin agent/x'
  'FOO=1 git push origin agent/x'
  'command git push origin agent/x'
  'nohup git push origin agent/x'
  'time git push origin agent/x'
  'timeout 30 git push origin agent/x'
  '/usr/bin/git push origin agent/x'
  '\git push origin agent/x'
  '"git" push origin agent/x'
  "g'i't push origin agent/x"
  '(git push origin agent/x)'
  '{ git push origin agent/x; }'
  '! git push origin agent/x'
  'if true; then git push origin agent/x; fi'
  'xargs git push origin agent/x'
  'find . -exec git push origin agent/x ;'
  # opciones globales de git: solo -C <ruta> literal
  "git -c user.name='x y' push origin agent/x"
  'git -c core.x=y push origin agent/x'
  'git -C "/ruta con espacios" push origin agent/x'
  "git -C '/ruta' push origin agent/x"
  'git -C $D push origin agent/x'
  'git -C /a -C /b push origin agent/x'
  'git --git-dir=/x push origin agent/x'
  'git --work-tree /y push origin agent/x'
  'git --no-pager push origin agent/x'
  'git -C push origin agent/x'
  'git -C -x push origin agent/x'
  'git -C /x -c a=b push origin agent/x'
  'git  -C  /x   push origin agent/x ; true'
  # push en cualquier parte, también entre comillas, variables o here-strings: no encaja, se bloquea
  'echo "git push --force origin feature"'
  "echo 'git push origin agent/x'"
  'git commit -m "no hacer git push --force"'
  'git commit -m "fix: arregla push"'
  "git commit -m \"don't push\""
  'git log --grep=push'
  'git log --oneline -n 3 # nota: push'
  'cat <<< "git push -f"'
  'sh <<< "git push -f"'
  "bash <<< 'git -c a=\"b c\" push --force origin x'"
  'zsh <<< "git push origin :main"'
  'sh <<< "git push origin agent/x"'
  'GIT_PUSH_TRACE=1 git status'
  'git PUSH origin agent/x'
  'git Push origin agent/x'
  'GIT PUSH origin agent/x'
  'bash scripts/pr-push.sh'
  # partir la palabra con comillas o barras invertidas no esquiva el disparador
  "git pu''sh -f origin main"
  'git pu""sh --force origin main'
  'git p\ush origin main'
  $'git pu\\\nsh origin main'
  "git 'pu'sh origin main"
  # rondas anteriores (HOLD de la PR #1775): intérpretes, eval, sh -, source, lectores de la entrada estándar
  "echo \"git -c user.name='x y' push --force origin feature\" | sh"
  "echo \"git -c user.name='x y' push --force origin feature\" | bash"
  "echo 'git -c \"user.name=x y\" push -f origin feature' | sh"
  "echo 'git \"-c\" \"a=b c\" push -f' | sh"
  "bash -c \"git -c a='b c' push origin +HEAD:main\""
  "eval 'git push --force'"
  'eval git push --force'
  "eval 'git' 'push' '-f'"
  "eval 'git push origin agent/x'"
  "sh -c \"git -c 'a=b c' push --force-with-lease origin main\""
  "bash -c \"bash -c \\\"git -c a='b c' push -f\\\"\""
  "zsh -c 'git push origin :main'"
  "bash -c \"git -c a='b c' push origin agent/x\""
  "echo 'git push origin HEAD:main' | sh"
  "echo 'git push origin HEAD:agent/foo' | sh"
  "echo 'git push origin x:refs/heads/main' | sh"
  "echo 'git push origin HEAD:main' | eval"
  "printf '%s\n' 'git -C /x push origin HEAD:main' | sh"
  "echo 'git -C /tmp/x push --force origin feat' | sh"
  "echo 'git --no-pager push origin main' | sh"
  "echo 'git -C /x push --delete origin main' | sh"
  "cmd='git push --force origin feature'; eval \"\$cmd\""
  "c='git push -f origin x'; echo \"\$c\" | sh"
  "c='git push -f origin x'; echo \"\$c\" | bash -"
  "c='git push -f origin x'; sh - <<< \"\$c\""
  "c='git push -f origin x'; source /dev/stdin <<< \"\$c\""
  "c='git push -f origin x'; . /dev/stdin <<< \"\$c\""
  "c='git push -f origin x'; source -- /dev/stdin <<< \"\$c\""
  "c='git push -f origin x'; echo \"\$c\" | bash -es arg"
  "c='git push -f origin x'; echo \"\$c\" | source /dev/stdin"
  "c='git push -f origin x'; { echo \"\$c\"; } | sh"
  "c='git push -f origin x'; (echo \"\$c\"; true) | sh"
  "c='git push -f origin x'; for x in a; do echo \"\$c\"; done | sh"
  "c='git push -f origin x'; if true; then echo \"\$c\"; fi | sh"
  "c='git push -f origin x'; echo \"\$c\" | (cd /; sh)"
  "c='git push -f origin x'; echo \"\$c\" | { cd /; sh; }"
  "c='git push -f origin x'; echo \"\$c\" |& sh"
  "c='git push -f origin x'; echo \"\$c\" 2>&1 | sh"
  "c='git push -f origin x'; echo \"\$c\" | tee /dev/null | sh"
  'echo "$(git push -f origin x)"'
  'git commit -m "$(git push --force origin x)"'
  'echo "`git push -f`"'
  'cat > f <<EOF
$(git push -f origin x)
EOF'
  'env -S "git push -f"'
  'env -S"git push -f"'
  'env --split-string="git push -f"'
  'env -iS "git push -f"'
  'env -vS "git push -f"'
  'env -S "git push origin agent/x"'
  '"$(which git)" push -f'
  '$(which git) push -f'
  '`which git` push --force'
  '$(command -v git) push --force origin x'
  'sudo $(echo git) push -f'
  'X=1 $(echo git) push -f'
  '$(which git) push origin agent/x'
  "{ echo 'git push -f'; } | sh"
  # antes del disparador ya eran bloqueos y siguen siéndolo
  'LANG=C git push --force origin feat'
  'env git push -f origin feat'
  'sudo git push --force origin feat'
  'echo $(git push --force origin feat)'
  '(git push --force origin feat)'
  'git -C /repo push --force origin feat'
  'git --no-pager push -f origin feat'
  'LANG=C git push origin main'
  'git -c core.x=y push origin main'
  'LANG=C git push --force-with-lease origin feat'
  'git push origin feat && ls -f'
  'LANG=C git push origin feat'
  'A=1 B=2 C=3 D=4 E=5 F=6 git push --force origin feat'
  # sin push: amend y reset --hard siguen como hoy
  'git commit --amend -m fix'
  'git reset --hard HEAD~1'
  'LANG=C git reset --hard HEAD~1'
  'echo $(git reset --hard)'
)
