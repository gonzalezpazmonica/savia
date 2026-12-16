#!/usr/bin/env bats
# nightly: serial (recorre el repo real; otra suite que crea o borra ficheros a la vez lo da por ilegible y sale 2)
# Ref: lecciones de seguridad L2 (datos en `python3 -c "…$x…"`) y L3 (`bash -c "…$x…"`,
# `eval …$x`, `source <(…$…)`), invariante de conteo L8.
# Contrato de scripts/lint-dato-en-programa.sh: un positivo y un negativo por clase,
# el repo real contra la lista base da 0, el conteo de ficheros analizados casa con
# un recuento independiente y un fichero ilegible da 2 (falla cerrado).
# LINT se puede sobrescribir para demostrar que los tests fallan sin el lint.

LINT="${LINT:-scripts/lint-dato-en-programa.sh}"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d)"
  mkdir -p "$R/scripts" "$R/.claude/hooks" "$R/projects/demo/scripts"
  # un fichero limpio para que el fixture nunca tenga 0 ficheros
  printf '#!/usr/bin/env bash\necho hola\n' > "$R/scripts/limpio.sh"
}
teardown() { chmod -R u+rwx "$R" 2>/dev/null || true; rm -rf "$R"; }

mk() { mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" > "$R/$1"; }
lint() { run bash "$REPO/$LINT" --root "$R" --no-baseline "$@"; }

# ------------------------------------------------------------ L2 python -c
@test "L2: python3 -c con \$x dentro de comillas dobles sale 1 y lo nombra" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nx="$1"\npython3 -c "print(\'$x\')"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:L2-python-c:python3 -c \"print('\$x')\""* ]]
}
@test "L2: python -c multilinea con \${var} en la segunda linea marca esa linea" {
  mk .claude/hooks/h.sh $'#!/usr/bin/env bash\npython -c "\nimport json\nprint(json.load(open(\'${f}\')))\n"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/hooks/h.sh:4:L2-python-c:"* ]]
}
@test "L2: python3 - con sys.argv y heredoc citado no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 - "$a" "$b" <<\'PY\'\nimport sys\nprint(sys.argv[1])\nPY'
  lint
  [ "$status" -eq 0 ]
}
@test "L2: python3 -c entre comillas simples con \$ literal no sale" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -c \'import sys; print(sys.argv[1], "$HOME")\' "$a"'
  lint
  [ "$status" -eq 0 ]
}
@test "L2: \\\$ escapado dentro de comillas dobles no es interpolacion" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -c "print(\'\\$x\')"'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ L3 bash -c / sh -c
@test "L3: bash -c con \$description dentro de comillas dobles sale 1" {
  mk projects/demo/scripts/run.sh $'#!/usr/bin/env bash\ntimeout 60 bash -c "run_task \'$description\'"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/run.sh:2:L3-shell-c:"* ]]
}
@test "L3: sh -c con \$(...) dentro de comillas dobles sale 1" {
  mk scripts/b.sh $'#!/bin/sh\nsh -c "echo $(cat $f)"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/b.sh:2:L3-shell-c:"* ]]
}
@test "L3: bash -c 'f \"\$@\"' _ \"\$arg\" no sale" {
  mk scripts/b.sh $'#!/usr/bin/env bash\nexport -f f\nbash -c \'f "$@"\' _ "$arg"'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ L3 eval
@test "L3: eval con \$ en el argumento sale 1" {
  mk scripts/c.sh $'#!/usr/bin/env bash\neval "echo $texto"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/c.sh:2:L3-eval:eval \"echo \$texto\""* ]]
}
@test "L3: eval tras ; y sin comillas tambien sale 1" {
  mk scripts/c.sh $'#!/usr/bin/env bash\ntrue; eval $cmd'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/c.sh:2:L3-eval:"* ]]
}
@test "L3: eval de literal sin \$ y la palabra eval en comentario no salen" {
  mk scripts/c.sh $'#!/usr/bin/env bash\neval \'set -o pipefail\'\n# no usar eval $x\necho evaluado\necho "WARNING: No eval at $pf"'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ L3 source <( )
@test "L3: source <( ... \$modelo ) sale 1" {
  mk scripts/d.sh $'#!/usr/bin/env bash\nsource <(resolver --model "$modelo")'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/d.sh:2:L3-source:"* ]]
}
@test "L3: . <( ... \${x} ) sale 1" {
  mk scripts/d.sh $'#!/usr/bin/env bash\n. <(printf "%s" "${x}")'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/d.sh:2:L3-source:"* ]]
}
@test "L3: source de fichero y source <( literal ) no salen" {
  mk scripts/d.sh $'#!/usr/bin/env bash\nsource "$DIR/lib.sh"\nsource <(echo FOO=1)'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ alcance
@test "fichero sin extension con shebang de shell se analiza; .py y fuera de rutas no" {
  mk projects/demo/scripts/vaults $'#!/usr/bin/env bash\neval "$x"'
  mk scripts/tool.py $'#!/usr/bin/env python3\nos.system("bash -c \\"$x\\"")'
  mk docs/ejemplo.sh $'#!/usr/bin/env bash\neval "$x"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/demo/scripts/vaults:2:L3-eval:"* ]]
  [[ "$output" != *"tool.py"* ]]
  [[ "$output" != *"docs/ejemplo.sh"* ]]
  [[ "$output" == *"ANALIZADOS: 2 ficheros"* ]]
}

# ------------------------------------------------------------ lista base
@test "lista base: hallazgo conocido no falla, uno nuevo si; entrada obsoleta solo avisa" {
  mk scripts/a.sh $'#!/usr/bin/env bash\neval "$conocido"\neval "$nuevo"'
  printf 'L3-eval\tscripts/a.sh\teval "$conocido"\nL3-eval\tscripts/borrado.sh\teval "$viejo"\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:L3-eval:eval \"\$nuevo\""* ]]
  [[ "$output" != *"scripts/a.sh:2:"* ]]
  [[ "$output" == *"AVISO"*"scripts/borrado.sh"* ]]
}
@test "lista base: casa por texto normalizado aunque cambie la linea y los espacios" {
  mk scripts/a.sh $'#!/usr/bin/env bash\n\n\n   eval    "$conocido"'
  printf 'L3-eval\tscripts/a.sh\teval "$conocido"\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
}
@test "boundary: dos lineas iguales con una sola entrada en la lista base da una nueva" {
  mk scripts/a.sh $'#!/usr/bin/env bash\neval "$x"\neval "$x"'
  printf 'L3-eval\tscripts/a.sh\teval "$x"\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:3:L3-eval:"* ]]
}
@test "lista base real: un python3 -c nuevo en scripts/ sale 1 y lo nombra" {
  mk scripts/nuevo-lint-fixture.sh $'#!/usr/bin/env bash\npython3 -c "print(\'$x\')"'
  run bash "$REPO/$LINT" --root "$R" --baseline "$REPO/scripts/lint-dato-en-programa.baseline"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/nuevo-lint-fixture.sh:2:L2-python-c:"* ]]
}

# ------------------------------------------------------------ falla cerrado
@test "error: fichero ilegible da 2 (falla cerrado)" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  mk scripts/x.sh $'#!/usr/bin/env bash\necho x'
  chmod 000 "$R/scripts/x.sh"
  lint
  [ "$status" -eq 2 ]
}
@test "error: lista base nonexistent da 2" {
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/no-existe"
  [ "$status" -eq 2 ]
}
@test "edge: zero ficheros que analizar (empty root) da 2" {
  E="$(mktemp -d)"
  run bash "$REPO/$LINT" --root "$E" --no-baseline
  rmdir "$E"
  [ "$status" -eq 2 ]
}

# ------------------------------------------------------------ repo real
@test "repo real contra la lista base da 0" {
  run bash "$REPO/$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
}
@test "repo real: ficheros analizados > 0 e igual al recuento independiente de shell" {
  run bash "$REPO/$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
  n="$(printf '%s\n' "$output" | sed -n 's/^ANALIZADOS: \([0-9][0-9]*\) ficheros$/\1/p')"
  expected="$(cd "$REPO" && git ls-files -co --exclude-standard -- scripts .claude/hooks projects \
    | awk -F/ '$1=="scripts" || ($1==".claude" && $2=="hooks") || ($1=="projects" && $3=="scripts")' \
    | while IFS= read -r f; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        case "$f" in *.sh|*.bash) echo "$f"; continue ;; esac
        head -n1 "$f" | grep -qE '^#!.*[/ ](ba|da|z|k)?sh([[:space:]]|$)' && echo "$f"
      done | sort -u | wc -l)"
  [ -n "$n" ]
  [ "$n" -gt 0 ]
  [ "$n" -eq "$expected" ]
}

# ------------------------------------------------------------ revisión PR #1715
# P1-1: el lint corre en la CI (ci.yml ejecuta validate-ci-local.sh --fresh-only --quick).
fresh_table() {
  awk "/^FRESH_CHECKS_DEFAULT='/{on=1} on{print} on && /'\$/{exit}" "$REPO/scripts/validate-ci-local.sh"
}
@test "CI: la tabla que ejecuta validate-ci-local --fresh-only lanza el lint y la comprobacion de lista base" {
  row="$(fresh_table | grep -F 'lint-dato-en-programa.sh')"
  [ -n "$row" ]
  [[ "$row" == *"bash scripts/lint-dato-en-programa.sh &&"* ]]
  [[ "$row" == *"lint-dato-en-programa.sh --baseline-shrinks-from origin/main"* ]]
}
@test "CI: la fila del lint pasa en el repo real" {
  cmd="$(fresh_table | grep -F 'lint-dato-en-programa.sh' | cut -d'|' -f2)"
  [ -n "$cmd" ]
  run bash -c "cd '$REPO' && $cmd"
  [ "$status" -eq 0 ]
}

# P2-2 (corrección): la lista base solo encoge.
mkgit() {
  git -C "$R" init -q
  git -C "$R" -c user.email=t@t -c user.name=t add -A
  git -C "$R" -c user.email=t@t -c user.name=t commit -qm base
}
B() { printf '%s\n' "$R/scripts/lint-dato-en-programa.baseline"; }
shrinks() { run bash "$REPO/$LINT" --root "$R" --baseline "$(B)" --baseline-shrinks-from "$1"; }
@test "lista base: crecer respecto a la referencia fails con 1 y nombra la entrada nueva" {
  printf '# cab\nL3-eval\tscripts/a.sh\teval "$x"\n' > "$(B)"
  mkgit
  printf 'L2-python-c\tscripts/b.sh\tpython3 -c "$y"\n' >> "$(B)"
  shrinks HEAD
  [ "$status" -eq 1 ]
  [[ "$output" == *'CRECE: L2-python-c scripts/b.sh python3 -c "$y"'* ]]
}
@test "lista base: encoger o quedar igual respecto a la referencia da 0" {
  printf '# cab\nL3-eval\tscripts/a.sh\teval "$x"\nL3-eval\tscripts/a.sh\teval "$z"\n' > "$(B)"
  mkgit
  shrinks HEAD
  [ "$status" -eq 0 ]
  printf '# otra cabecera\nL3-eval\tscripts/a.sh\teval "$x"\n' > "$(B)"
  shrinks HEAD
  [ "$status" -eq 0 ]
}
@test "lista base: duplicar una entrada existente tambien fails con 1" {
  printf 'L3-eval\tscripts/a.sh\teval "$x"\n' > "$(B)"
  mkgit
  printf 'L3-eval\tscripts/a.sh\teval "$x"\n' >> "$(B)"
  shrinks HEAD
  [ "$status" -eq 1 ]
}
@test "lista base: la referencia sin lista base (alta del lint) da 0; referencia invalid da 2" {
  mkgit
  printf 'L3-eval\tscripts/a.sh\teval "$x"\n' > "$(B)"
  shrinks HEAD
  [ "$status" -eq 0 ]
  shrinks no-existe-ref
  [ "$status" -eq 2 ]
}

# P2-1 (seguridad): python3 -I, un re.py en el directorio actual no secuestra los imports.
@test "un re.py plantado en el directorio actual no se importa (python3 -I)" {
  C="$R/cwd-hostil"
  mkdir -p "$C"
  printf 'raise SystemExit(42)\n' > "$C/re.py"
  run bash -c "cd '$C' && bash '$REPO/$LINT' --root '$R' --no-baseline"
  [ "$status" -eq 0 ]
  [[ "$output" == *"NUEVOS: 0"* ]]
}

# P2-2 (seguridad): evasiones reproducidas por la revisora.
@test "L2: python3 -W ignore -c (opcion con argumento) sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -W ignore -c "print($x)"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L2-python-c:"* ]]
}
@test "L3: bash --norc -c (opcion larga) sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nbash --norc -c "echo $x"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L3-shell-c:"* ]]
}
@test "L3: zsh -c, dash -c y ksh -c salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nzsh -c "echo $x"\ndash -c "echo $y"\nksh -c "echo $z"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L3-shell-c:"* ]]
  [[ "$output" == *"scripts/a.sh:3:L3-shell-c:"* ]]
  [[ "$output" == *"scripts/a.sh:4:L3-shell-c:"* ]]
}
@test "L3: command eval y builtin eval salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\ncommand eval "$x"\nbuiltin eval "$y"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L3-eval:"* ]]
  [[ "$output" == *"scripts/a.sh:3:L3-eval:"* ]]
}
@test "L2: python3 -u fichero.py -c no es python -c (negative: sin falso positivo)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -u tool.py -c "$x"'
  lint
  [ "$status" -eq 0 ]
}

# ------------------------------------------------------------ lista base sin entradas muertas (PR #1715, P2-1)
@test "lista base: una entrada que no casa con ningun hallazgo actual hace fallar el repo real" {
  run bash "$REPO/$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
  local muertas
  muertas="$(printf '%s\n' "$output" | grep -c '^AVISO: entrada de la lista base que ya no casa' || true)"
  # run mezcla stdout y stderr: cada entrada muerta sale como una linea AVISO
  [ "$muertas" -eq 0 ] || { printf '%s\n' "$output" | grep '^AVISO' | head -5; return 1; }
}
@test "lista base: sin entradas muertas (negativo) no emite ningun AVISO" {
  mk scripts/a.sh $'#!/usr/bin/env bash\neval "$conocido"'
  printf 'L3-eval\tscripts/a.sh\teval "$conocido"\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 0 ]
  [[ "$output" != *"AVISO"* ]]
}

# ------------------------------------------------------------ revision de seguridad de #1715 (P2-3, P2-4)
@test "L2: backticks dentro de comillas dobles de python3 -c salen 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -c "print(`cat f`)"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L2-python-c:"* ]]
}
@test "L2: un backtick escapado o entre comillas simples no sale (negativo)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -c "print(\\`x\\`)"\npython3 -c \'print(`x`)\''
  lint
  [ "$status" -eq 0 ]
}
@test "L3: sh -c -- \"...\$x\" (separador -- tras -c) sale 1" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nsh -c -- "echo $x"'
  lint
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/a.sh:2:L3-shell-c:"* ]]
}
@test "L3: sh -c -- con comillas simples y argumentos posicionales no sale (negativo)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\nsh -c -- \'echo "$1"\' _ "$x"'
  lint
  [ "$status" -eq 0 ]
}
@test "error: cadena de python3 -c sin cerrar da 2 (falla cerrado)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\npython3 -c "print(1)'
  lint
  [ "$status" -eq 2 ]
  [[ "$output" == *"sin cerrar"* ]]
}
@test "error: lista base mal formada da 2 (falla cerrado)" {
  mk scripts/a.sh $'#!/usr/bin/env bash\neval "$x"'
  printf 'L3-eval\tscripts/a.sh\n' > "$R/base"
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/base"
  [ "$status" -eq 2 ]
  [[ "$output" == *"mal formada"* ]]
}

@test "validate-ci-local.sh sigue bajo vigilancia L3: la comprobación de frescura es una entrada conocida, no código invisible" {
  # La ejecución de la variable $check no puede cambiar de sintaxis para esquivar el lint.
  run bash "$REPO/$LINT" --root "$REPO" --no-baseline
  [[ "$output" == *"scripts/validate-ci-local.sh"*"L3-shell-c"* || "$output" == *"L3-shell-c"*"scripts/validate-ci-local.sh"* ]]
  grep -q $'^L3-shell-c\tscripts/validate-ci-local.sh\t' "$REPO/scripts/lint-dato-en-programa.baseline"
}
