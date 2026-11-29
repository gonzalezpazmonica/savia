#!/usr/bin/env bats
# Ref: docs/rules/domain/document-cycle-stop.md
# Aviso de la regla de parada de ciclos documentales: toda enmienda o versión nueva
# de una spec, fechada desde la entrada en vigor, declara un motivo admitido.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/document-cycle-check.sh"
  FIX="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$FIX/docs/specs"
}

spec_with() {
  # $1 = nombre de fichero, $2 = cuerpo de la sección de enmienda
  printf -- '---\nstatus: APPROVED\n---\n# SE-999 — Fixture\n\n## Problema\n\nTexto.\n\n%s\n\n## Otra sección\n\nMotivo de la versión: dato nuevo\n' "$2" > "$FIX/docs/specs/$1"
}

@test "enmienda reciente sin motivo produce un aviso con fichero y encabezado" {
  spec_with SE-999-a.spec.md "## Enmienda 2026-11-28 (pendiente de aprobación)

Añade un criterio."
  run bash "$SCRIPT" --root "$FIX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARN document-cycle: docs/specs/SE-999-a.spec.md"* ]]
  [[ "$output" == *"Enmienda 2026-11-28"* ]]
}

@test "el motivo de otra sección no cuenta para la enmienda" {
  # La línea de motivo está en «Otra sección», fuera de la enmienda.
  spec_with SE-999-b.spec.md "## Enmienda 2026-11-29

Sin motivo aquí."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-b.spec.md"* ]]
}

@test "enmienda reciente con motivo admitido no avisa" {
  for m in "dato nuevo" "consumidor nuevo" "decisión humana — 2026-11-28 «sí»" "errata" "seguridad"; do
    spec_with SE-999-c.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** $m (detalle)"
    run bash "$SCRIPT" --root "$FIX"
    [ "$status" -eq 0 ]
    [[ "$output" != *"WARN"* ]] || { echo "motivo '$m' no aceptado: $output"; return 1; }
  done
}

@test "motivo no admitido (mejora de redacción) avisa" {
  spec_with SE-999-d.spec.md "## Enmienda 2026-11-30

**Motivo de la versión:** mejora de redacción"
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-d.spec.md"* ]]
}

@test "enmiendas anteriores a la entrada en vigor no avisan" {
  spec_with SE-999-e.spec.md "## Enmienda propuesta 2026-11-09 (repriorización)

Sin motivo."
  run bash "$SCRIPT" --root "$FIX"
  [ "$status" -eq 0 ]
  [[ "$output" != *"WARN"* ]]
}

@test "--since mueve la fecha de entrada en vigor" {
  spec_with SE-999-f.spec.md "## Enmienda propuesta 2026-11-09

Sin motivo."
  run bash "$SCRIPT" --root "$FIX" --since 2026-11-01
  [[ "$output" == *"SE-999-f.spec.md"* ]]
}

@test "encabezado de nivel 3 también se revisa" {
  spec_with SE-999-g.spec.md "### Enmienda 2026-12-01

Nada."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-g.spec.md"* ]]
}

@test "sin directorio de specs: silencio y salida 0" {
  run bash "$SCRIPT" --root "$BATS_TEST_TMPDIR/vacio"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "el repo real no tiene enmiendas recientes sin motivo" {
  run bash "$SCRIPT" --root "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [[ "$output" != *"WARN"* ]] || { echo "$output"; return 1; }
}

@test "validate-ci-local lanza el aviso también en --quick" {
  grep -q 'check_document_cycle &' "$REPO_ROOT/scripts/validate-ci-local.sh"
  grep -q 'scripts/document-cycle-check.sh' "$REPO_ROOT/scripts/validate-ci-local.sh"
}

# ── Revisión r1 ────────────────────────────────────────────────────────────

@test "B1: una sección fechada «(añadida AAAA-MM-DD)» sin motivo avisa" {
  spec_with SE-999-h.spec.md "## Salvaguarda de retirada (añadida 2026-11-28)

Texto añadido sin motivo."
  run bash "$SCRIPT" --root "$FIX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SE-999-h.spec.md"* ]]
  [[ "$output" == *"Salvaguarda de retirada"* ]]
}

@test "B1: sección «(añadida …)» anterior a la entrada en vigor no avisa" {
  spec_with SE-999-i.spec.md "## Salvaguarda (añadida 2026-11-01)

Sin motivo."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" != *"WARN"* ]]
}

@test "B1: «decisión humana» sin fecha ni texto literal entre comillas avisa" {
  spec_with SE-999-j.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** decisión humana — la operadora aprobó adoptar la idea."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-j.spec.md"* ]]
}

@test "B1: «decisión humana» con fecha y cita literal no avisa" {
  spec_with SE-999-k.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** decisión humana — 2026-11-28, la persona: «sí, adóptalo como criterio»."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" != *"WARN"* ]] || { echo "$output"; return 1; }
}

@test "N1: un comentario «# …» dentro de un bloque cercado no cierra la enmienda" {
  spec_with SE-999-l.spec.md "## Enmienda 2026-11-28

\`\`\`bash
# comentario de ejemplo
echo hola
\`\`\`

**Motivo de la versión:** errata — referencia rota."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" != *"WARN"* ]] || { echo "$output"; return 1; }
}

@test "N2: un motivo que solo empieza por la palabra admitida avisa" {
  for m in "erratas varias y reescritura" "seguridades de estilo"; do
    spec_with SE-999-m.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** $m"
    run bash "$SCRIPT" --root "$FIX"
    [[ "$output" == *"SE-999-m.spec.md"* ]] || { echo "motivo '$m' aceptado"; return 1; }
  done
}

@test "N3: «Motivo de la Versión:» con mayúscula se reconoce" {
  spec_with SE-999-n.spec.md "## Enmienda 2026-11-28

**Motivo de la Versión:** dato nuevo — medición en main."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" != *"WARN"* ]] || { echo "$output"; return 1; }
}

@test "B1: «decisión humana» con fecha pero sin cita literal avisa" {
  spec_with SE-999-o.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** decisión humana — 2026-11-28, la operadora aprobó adoptar la idea."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-o.spec.md"* ]]
}

@test "B1: «decisión humana» con cita pero sin fecha avisa" {
  spec_with SE-999-p.spec.md "## Enmienda 2026-11-28

**Motivo de la versión:** decisión humana — la persona: «sí, adóptalo»."
  run bash "$SCRIPT" --root "$FIX"
  [[ "$output" == *"SE-999-p.spec.md"* ]]
}
