#!/usr/bin/env bats
# SE-549 — la spec PROPOSED ya trae los encabezados canónicos de la puerta de comprensión
# (SE-505), de modo que al pasar a APPROVED solo quede rellenar la confirmación de la persona.
# Se simula APPROVED sobre una copia: la confirmación pendiente sigue fallando (y debe,
# porque no se inventa), pero ningún encabezado estructural puede faltar.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  SPEC=$(ls docs/propuestas/SE-549-*.md | head -1)
  COPY="$BATS_TEST_TMPDIR/SE-549-copia.md"
  sed 's/^status: PROPOSED/status: APPROVED/' "$SPEC" > "$COPY"
}

@test "SE-549 simulada APPROVED no pierde ningún encabezado de la puerta de comprensión" {
  run python3 scripts/comprehension-gate.py --root . --spec "$COPY"
  [[ "$output" != *"falta «### Palabras de la persona»"* ]]
  [[ "$output" != *"falta el bloque de confirmación"* ]]
  [[ "$output" != *"falta «## Slice S0"* ]]
}

@test "SE-549 sigue sin inventar la confirmación: APPROVED simulada falla por confirmación vacía" {
  run python3 scripts/comprehension-gate.py --root . --spec "$COPY"
  [ "$status" -ne 0 ]
  [[ "$output" == *"confirmación"* ]]
}

@test "SE-549 AC-7 dice que el control real pasa el corpus por shell_writes_gate" {
  run grep -c '^- \*\*AC-7\.\*\*.*shell_writes_gate' "$SPEC"
  [ "$output" -ge 1 ]
}
