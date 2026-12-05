#!/usr/bin/env bats
# SE-540 y SE-541 — coherencia de las specs de las adopciones externas (2026-11-28).
# Ref: docs/specs/SE-540-tdd-gate-rojo-verde.spec.md
# Ref: docs/specs/SE-541-gate-de-no-cubierto-en-las-cupulas.spec.md
# Un caso por hallazgo de la revisión de corrección (HOLD en 05d68dd37).
# Límite declarado: lo textual prueba que la frase está, no que el diseño sea correcto.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
S540="$REPO_ROOT/docs/specs/SE-540-tdd-gate-rojo-verde.spec.md"
S541="$REPO_ROOT/docs/specs/SE-541-gate-de-no-cubierto-en-las-cupulas.spec.md"
LOG541="$REPO_ROOT/docs/propuestas/LOG.d/SE-541-PROPOSED.md"
PLAN541="$REPO_ROOT/docs/propuestas/planning.d/SE-541.json"

# section <fichero> <título exacto de la cabecera ##/###>: imprime el cuerpo hasta la siguiente cabecera.
section() {
  awk -v h="$2" '
    /^#+ / { if (on) exit; t=$0; sub(/^#+ /, "", t); if (t == h) { on=1; next } }
    on { print }
  ' "$1"
}

@test "hallazgo 1: SE-541 con escenas confirmadas no dice «sin confirmar» en ningún sitio" {
  # La sección Confirmación tiene fecha y respuesta reales.
  section "$S541" "Confirmación" | grep -q 'fecha: 2026-11-28'
  for f in "$S541" "$LOG541" "$PLAN541"; do
    run grep -in 'sin confirmar' "$f"
    [ "$status" -ne 0 ] || { echo "contradicción en $f: $output"; false; }
  done
  # La aprobación ya no pide confirmar las escenas, sino el prototipo de S0.
  run section "$S541" "Aprobación"
  [[ "$output" != *"Antes: confirmación de las escenas"* ]]
  [[ "$output" == *"prototipo"* ]]
}

@test "hallazgo 2: SE-540 mide en S0 el código de salida de PostToolUse Bash en los dos frontends" {
  run grep -n '^| S0 |' "$S540"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PostToolUse"* ]]
  [[ "$output" == *"OpenCode"* ]]
  [[ "$output" == *"Claude Code"* ]]
  # Regla de cierre: sin campo fiable no hay rojo-verde en ese frontend.
  grep -q 'sin campo fiable' "$S540"
}

@test "hallazgo 3: SE-540 define la suite completa y limpia PROD_DIRTY en cualquier fase" {
  # Definición de suite completa ligada a la orden declarada, sin filtro de ficheros.
  grep -q '\*\*Suite completa\*\*' "$S540"
  # Fila de la tabla D1: suite completa con salida 0 en cualquier fase → PROD_DIRTY=0.
  run grep -n '^| PostToolUse `Bash` | suite completa con salida 0 en cualquier fase' "$S540"
  [ "$status" -eq 0 ]
  [[ "$output" == *'PROD_DIRTY=0'* ]]
  # AC de regresión con la secuencia rojo → verde → producción en green → suite completa.
  run grep -n '^| AC-13 |' "$S540"
  [ "$status" -eq 0 ]
  [[ "$output" == *'green'* ]]
  [[ "$output" == *'Stop'* ]]
}

@test "hallazgo 4: SE-540 declara su postura ante la congelación de autoridad (#1668)" {
  run section "$S540" "Choque con la congelación de autoridad (#1668)"
  [ -n "$output" ]
  [[ "$output" == *"docs/ROADMAP.md"* ]]
  [[ "$output" == *"TDD cruzado"* ]]
  [[ "$output" == *"operadora"* ]]
  # La cabecera ya no afirma que no crea autoridad sin matizar D4.
  run grep -n 'No crea autoridad nueva: no concede nada, solo bloquea antes y mejor\.' "$S540"
  [ "$status" -ne 0 ]
}

@test "hallazgo 5: SE-540 y SE-541 llevan resource: junto a origin: (sin WARN MISSING_RESOURCE)" {
  for f in "$S540" "$S541"; do
    run awk '/^---$/{n++; next} n==1 && /^resource: https:\/\//{found=1} END{exit !found}' "$f"
    [ "$status" -eq 0 ] || { echo "sin resource: en $f"; false; }
  done
}

# ── Segunda ronda de revisión (HOLD en d92103a81) ──

@test "ronda 2, P2 bloqueante 1: una orden con tubería o encadenada no cuenta como verde ni limpia PROD_DIRTY" {
  run section "$S540" "D2 — Qué es una orden de test"
  # Regla simétrica: tampoco verde, y cubre los encadenamientos, no solo los filtros.
  [[ "$output" == *"ni como verde"* ]]
  for tok in '`;`' '`&&`' '`||`' 'subshell'; do
    [[ "$output" == *"$tok"* ]] || { echo "D2 no cubre $tok"; false; }
  done
  [[ "$output" == *"no limpia \`PROD_DIRTY\`"* ]]
  # AC de regresión con los dos casos del hallazgo, Stop bloqueando.
  run grep -n '^| AC-4 |' "$S540"
  [[ "$output" == *'tail -5'* ]]
  # En una celda de tabla la barra va escapada: `pytest \|\| true`.
  [[ "$output" == *'\|\| true'* ]]
  [[ "$output" == *'green'* ]]
  [[ "$output" == *'Stop'* ]]
}

@test "ronda 2, P2 2: sin **Test command:** no hay limpieza de PROD_DIRTY (no se adivina la forma completa)" {
  # La regla que daba suite parcial (go test) o ninguna (bats) ya no está.
  run grep -n 'la suite completa es la orden reconocida de D2 sin argumentos de selección' "$S540"
  [ "$status" -ne 0 ]
  grep -q 'Sin orden declarada no hay suite completa' "$S540"
  grep -q 'go test' "$S540"
}

@test "ronda 2, P2 3: la spec dice dónde se declara la orden de la raíz del workspace y si --quick cuenta" {
  run section "$S540" "D2 — Qué es una orden de test"
  [[ "$output" == *"raíz del workspace"* ]]
  [[ "$output" == *"\`CLAUDE.md\` raíz"* ]]
  [[ "$output" == *"--quick"* ]]
  # Precondición para pasar a bloqueante: la orden de la raíz declarada.
  grep -q 'orden de la raíz declarada' "$S540"
}

@test "ronda 2, P2 4: las filas de AC van en orden numérico" {
  nums=$(grep -oE '^\| AC-[0-9]+ \|' "$S540" | grep -oE '[0-9]+')
  [ "$nums" = "$(printf '%s\n' $nums | sort -n)" ]
}
