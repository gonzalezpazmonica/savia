#!/usr/bin/env bats
# Contrato de scripts/lint-skill-shell-injection.sh.
# Sintaxis (docs de Claude Code, «Inject dynamic context», code.claude.com/docs/en/slash-commands):
#   «The !`<command>` syntax runs shell commands before the skill content is sent to Claude.»
#   «The inline form is only recognized when ! appears at the start of a line or immediately after
#    whitespace.»  «For multi-line commands, use a fenced code block opened with ```!»
#
# Sondas reproducibles (revisiones r1 y r2, `claude -p "/cmd"` con un comando de proyecto en
# un repo git temporal; la salida contenía el centinela, así que Claude Code ejecutó la línea):
#   inline en bloque:   ```bash / !`echo hola` / ```                 -> salida inyectada
#   fence sangrado:     4 espacios + ``` / indentado / ```! / echo CENTINELA$((6*7))  -> CENTINELA42
#   fence sin cerrar:   ``` / sin cerrar / ```! / echo TESTIGO$((5*5))                -> TESTIGO25
# Conclusión: Claude Code aplica sus patrones sobre el texto completo, sin anidamiento de bloques
# ni ancla para ```!. La forma de comillas dobles se marca por precaución: Claude Code no la ejecuta.
# `>!`cmd`` y `-!`cmd`` no se marcan: la doc exige inicio de línea o espacio antes de `!`.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT="$REPO/scripts/lint-skill-shell-injection.sh"
  R="$(mktemp -d)"
  mkdir -p "$R/.claude/skills/ejemplo" "$R/.claude/commands"
}
teardown() { rm -rf "$R"; }

@test "skill con linea inline de ejecucion de shell falla" {
  printf -- '---\nname: x\n---\n\n- Diff: !`gh pr diff`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/skills/ejemplo/SKILL.md:5"* ]]
}

@test "inline al inicio de linea falla" {
  printf '!`date`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
}

@test "bloque con fence de ejecucion falla" {
  printf 'Entorno\n\n```!\nnode --version\n```\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "fichero auxiliar de la skill con la sintaxis falla" {
  printf 'ok\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  printf 'x: !`id`\n' > "$R/.claude/skills/ejemplo/ref.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"ref.md:1"* ]]
}

@test "comando con la sintaxis falla" {
  printf -- '---\ndescription: c\n---\nEstado: !`git status`\n' > "$R/.claude/commands/c.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *".claude/commands/c.md:4"* ]]
}

@test "! inocente en prosa pasa" {
  printf 'Cuidado! No borres nada!\nEsto `no es!` shell. Dijo: "hola!" y !importante.\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 0 ]
}

@test "KEY= pegado a la sintaxis (no reconocido) pasa" {
  printf 'KEY=!`cmd`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 0 ]
}

@test "! pegado a un caracter previo (cita, guion) no se reconoce y pasa" {
  printf '>!`cmd`\n-!`cmd`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 0 ]
}

@test "! suelto (test de condicion) dentro de bloque de codigo pasa" {
  printf 'Ejemplo bash:\n\n```bash\nif [ ! -f x ]; then echo no; fi\n```\n\n~~~\nif [ ! -d y ]; then :; fi\n~~~\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 0 ]
}

@test "inline dentro de bloque bash con tres comillas falla (Claude Code lo ejecuta, ver sondas en la cabecera)" {
  printf 'Ejemplo:\n\n```bash\n!`echo hola`\n```\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:4"* ]]
}

@test "inline dentro de bloque ~~~ falla" {
  printf '~~~\n!`ls`\n~~~\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:2"* ]]
}

@test "bloque ~~~! de ejecucion falla" {
  printf 'Entorno\n\n~~~!\nnode --version\n~~~\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "bloque de ejecucion con sangria falla" {
  printf 'Entorno\n\n      ```!\n      node --version\n      ```\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "fence de ejecucion real tras un fence con sangria de 4 espacios falla (bypass medido en r2: CENTINELA42)" {
  printf '    ```\nindentado\n\n```!\necho CENTINELA$((6*7))\n```\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:4"* ]]
}

@test "fence de ejecucion tras un fence sin cerrar falla (bypass medido en r2: TESTIGO25)" {
  printf '```\nsin cerrar\n```!\necho TESTIGO$((5*5))\n```\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "~~~! dentro de un bloque abierto falla" {
  printf '~~~\nabierto\n~~~!\nid\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "fence de ejecucion dentro de un bloque de 4 comillas falla" {
  printf '````md\n```!\nid\n```\n````\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:2"* ]]
}

@test "tras un bloque de ejemplo cerrado, la sintaxis vuelve a detectarse" {
  printf '```bash\necho hi\n```\n!`ls`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:4"* ]]
}

@test "fichero con un byte no UTF-8 se analiza igual (bypass medido en r1: LATIN42)" {
  printf 'Caf\xe9\n!`id`\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:2"* ]]
}

@test "fichero no UTF-8 sin sintaxis cuenta como analizado" {
  printf 'Caf\xe9 limpio\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS: 1 ficheros"* ]]
}

@test "orden con delimitador de comillas invertidas dobles falla" {
  printf 'Hoy\n\n!``echo `date` ``\n' > "$R/.claude/skills/ejemplo/SKILL.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SKILL.md:3"* ]]
}

@test "orden inline cuyo cierre va seguido de otra comilla invertida falla" {
  printf 'Caso A: !`echo AAA$((2*3))``\n' > "$R/.claude/commands/pa.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"pa.md:1"* ]]
}

@test "fence de ejecucion en mitad de una linea falla" {
  printf 'Caso B: texto ```!\necho BBB\n```\n' > "$R/.claude/commands/pb.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"pb.md:1"* ]]
}

@test "orden inline que ocupa dos lineas falla con la linea de inicio" {
  printf 'Intro\nCaso C: !`echo CCC &&\necho CC2`\n' > "$R/.claude/commands/pc.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"pc.md:2"* ]]
}

@test "orden inline precedida de U+FEFF falla (el \\s de JavaScript lo incluye)" {
  printf 'x \357\273\277!`id`\n' > "$R/.claude/commands/pd.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *"pd.md:1"* ]]
}

@test "un salto de pagina previo no desplaza la linea ni el texto del hallazgo" {
  printf 'a\014b\n!`id`\n' > "$R/.claude/commands/pe.md"
  run bash "$LINT" --root "$R"
  [ "$status" -eq 1 ]
  [[ "$output" == *'pe.md:2:!`id`'* ]]
  [ "$(grep -c 'pe.md:' <<<"$output")" -eq 1 ]
}

@test "main (el repo real) pasa" {
  run bash "$LINT" --root "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ANALIZADOS:"* ]]
}

@test "opcion desconocida es error de uso" {
  run bash "$LINT" --nada
  [ "$status" -eq 2 ]
}

@test "enganchado a la tabla de comprobaciones de validate-ci-local.sh" {
  run grep -F 'lint-skill-shell-injection.sh' "$REPO/scripts/validate-ci-local.sh"
  [ "$status" -eq 0 ]
}
