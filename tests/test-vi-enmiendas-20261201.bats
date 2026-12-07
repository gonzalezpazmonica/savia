#!/usr/bin/env bats
# Ref: docs/specs/SE-530-hecho-verificado.spec.md, docs/specs/SE-453-gate-result-contract.spec.md
# Enmiendas 2026-12-01 (ejecución verificable): las afirmaciones medidas que hacen sobre el
# código tienen que seguir siendo ciertas, y las enmiendas no cambian en silencio un AC vigente.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SPECS="$REPO_ROOT/docs/specs"
  S530="$SPECS/SE-530-hecho-verificado.spec.md"
  S453="$SPECS/SE-453-gate-result-contract.spec.md"
}

# Texto de TODAS las secciones «## Enmienda 2026-12-01 …» (una spec puede tener varias el mismo día),
# cada una hasta el siguiente encabezado de nivel 2.
enmienda() {
  awk '/^## Enmienda 2026-12-01/{on=1; print; next} /^## /{on=0} on{print}' "$1"
}

@test "SE-530 E-1: la afirmación sobre quién produce pruebas_base coincide con la orden citada" {
  sec="$(enmienda "$S530")"
  # La afirmación vieja daba como salida de `git grep pruebas_base` algo que esa orden no devuelve.
  [[ "$sec" != *'`git grep pruebas_base` → solo `hecho-verificado.py:161`'* ]]
  # La afirmación nueva cita la orden exacta y su salida completa.
  [[ "$sec" == *'`git grep -l pruebas_base -- scripts`'* ]]
  got="$(cd "$REPO_ROOT" && git grep -l pruebas_base -- scripts | tr '\n' ' ')"
  [ "$got" = "scripts/hecho-verificado.py " ]
  # Y reconoce al productor que nombra el prerregistro congelado.
  [[ "$sec" == *'SE-530-S1-prerregistro.md:26'* ]]
}

@test "SE-530 E-1: la enmienda no cambia AC-1.5 ni la definición congelada de H9" {
  sec="$(enmienda "$S530")"
  # AC-1.5 (tests/bats/hecho-verificado.bats) exige que el entero `pruebas_base` dé ci_base.
  [[ "$sec" != *'(entero) → `ci_propio`'* ]]
  [[ "$sec" != *'volver a aceptar el entero'* ]]
  [[ "$sec" != *'con el entero aceptado como'* ]]
  # La compatibilidad se declara de forma explícita.
  [[ "$sec" == *'AC-1.5'* ]]
}

@test "enmiendas 2026-12-01: el motivo de la versión no parte un párrafo" {
  for f in "$SPECS"/SE-444-*.spec.md "$SPECS"/SE-453-*.spec.md "$SPECS"/SE-470-*.spec.md \
           "$SPECS"/SE-495-*.spec.md "$SPECS"/SE-502-*.spec.md "$S530"; do
    run awk '/^\*\*Motivo de la versión:\*\*/{ if (prev != "") { print FILENAME": línea anterior no vacía"; bad=1 } want=1; prev=$0; next }
             want { if ($0 != "") { print FILENAME": línea siguiente no vacía"; bad=1 } want=0 }
             { prev=$0 } END { exit bad }' "$f"
    echo "$output"
    [ "$status" -eq 0 ]
  done
}

@test "SE-453: la enmienda lista cada fichero que devuelve la orden citada" {
  sec="$(enmienda "$S453")"
  cmd="git grep -lE 'gate-result\\.sh|gate_result_emit|gate-result: |gate-result-contract' -- scripts"
  [[ "$sec" == *"\`$cmd\`"* ]]
  files="$(cd "$REPO_ROOT" && git grep -lE 'gate-result\.sh|gate_result_emit|gate-result: |gate-result-contract' -- scripts)"
  [ -n "$files" ]
  missing=""
  for f in $files; do
    b="$(basename "$f")"
    [[ "$sec" == *"\`$b\`"* ]] || missing="$missing $b"
  done
  echo "faltan:$missing"
  [ -z "$missing" ]
  # Cada fichero está en un solo bloque (emisores o lectores), y el gate de confidencialidad de PR
  # está entre los emisores, que son los que cubre E2.
  emis="$(printf '%s\n' "$sec" | awk '/^- \*\*Emisores\*\*/{on=1} /^- \*\*Lectores\*\*/{on=0} on')"
  lect="$(printf '%s\n' "$sec" | awk '/^- \*\*Lectores\*\*/{on=1; print; next} on && /^- \*\*|^$/{exit} on')"
  [ -n "$emis" ] && [ -n "$lect" ]
  [[ "$emis" == *'`confidentiality-scan.sh` (gate de confidencialidad de PR)'* ]]
  for f in $files; do
    b="$(basename "$f")"
    n=0
    [[ "$emis" == *"\`$b\`"* ]] && n=$((n + 1))
    # En lectores, cada entrada es «`fichero` (qué hace)»; un nombre citado dentro del paréntesis no cuenta.
    [[ "$lect" == *"\`$b\` ("* ]] && n=$((n + 1))
    echo "$b → $n"
    [ "$n" -eq 1 ]
  done
}

@test "SE-530: la enmienda no publica recuentos de la operación local sin fuente versionada" {
  sec="$(enmienda "$S530")"
  [[ "$sec" != *'la quema'* ]]
  [[ "$sec" != *'41 HOLD'* ]]
}
