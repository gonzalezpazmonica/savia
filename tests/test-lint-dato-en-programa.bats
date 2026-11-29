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
@test "lista base: dos lineas iguales con una sola entrada da una nueva" {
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
@test "fichero ilegible da 2" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  mk scripts/x.sh $'#!/usr/bin/env bash\necho x'
  chmod 000 "$R/scripts/x.sh"
  lint
  [ "$status" -eq 2 ]
}
@test "lista base ilegible da 2" {
  run bash "$REPO/$LINT" --root "$R" --baseline "$R/no-existe"
  [ "$status" -eq 2 ]
}
@test "sin ficheros que analizar da 2" {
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
