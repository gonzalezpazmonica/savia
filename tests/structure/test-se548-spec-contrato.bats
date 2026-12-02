#!/usr/bin/env bats
# SE-548 (PROPOSED): contrato de la spec final. SE-548 extiende SE-488 al caso de los
# contratos de Yema: reutiliza su verificación y deja aquí solo lo propio de Yema.
# Cada comprobación se puede romper con SPEC=<copia mutada> (SE-456: un test que no
# puede fallar no vale). Sustituye a los tres bats de las rondas r1-r3.

setup() {
  REPO_DIR="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SPEC="${SPEC:-$REPO_DIR/docs/specs/SE-548-aprobar-contratos-de-yema-por-pr.spec.md}"
  SE488="$REPO_DIR/docs/specs/SE-488-approvals-by-pr-merge.spec.md"
  [ -f "$SPEC" ]
}

seccion() { sed -n "/^##\{1,2\} $1/,/^##/p" "$SPEC" | sed '1!{/^##/d}' ; }
linea() { grep -F -- "$1" "$SPEC" | head -1; }

@test "extensión: cita SE-488 en related_specs y declara que manda SE-488" {
  sed -n '1,/^---$/p;' "$SPEC" | grep -q '^related_specs:.*SE-488'
  grep -q 'manda SE-488' "$SPEC"
  [ -f "$SE488" ]
}

@test "extensión: reutiliza el verificador y el formato de SE-488, sin segundo formato" {
  grep -q 'scripts/approval-receipt.py' "$SPEC"
  grep -q 'yema-contrato' "$SPEC"
  grep -q 'aprobacion/1' "$SPEC"
  grep -q 'libro de consumidos' "$SPEC"
  grep -q 'No crea un segundo formato' "$SPEC"
}

@test "contradicciones: la tabla anota lo retirado y cita SE-488 R2" {
  seccion 'Contradicciones' | grep -q 'merged_by'
  seccion 'Contradicciones' | grep -q 'R2.4'
  seccion 'Contradicciones' | grep -q 'aprobacion_github'
  seccion 'Contradicciones' | grep -q 'merge_sha_base'
}

@test "retirado: sin API de merged_by como decisión, sin repo público de contratos ni recibo propio" {
  ! grep -q 'aprobar-pr' "$SPEC"
  ! grep -q 'aprobacion_por_pr' "$SPEC"
  ! grep -q 'descartada' "$SPEC"
  ! grep -q 'huella_vista' "$SPEC"
  ! grep -q '{{ESTADO}}' "$SPEC"
}

@test "propio de Yema D1: huella completa de contrato.huella(c) y el contrato no viaja" {
  seccion 'D1' | grep -q 'contrato.huella'
  seccion 'D1' | grep -q '64'
  seccion 'D1' | grep -q 'no viaja'
}

@test "propio de Yema D2: contrato activo único, sustituye material y atómico" {
  seccion 'D2' | grep -q 'sustituye'
  seccion 'D2' | grep -q 'huella'
  seccion 'D2' | grep -q 'atómic'
  seccion 'D2' | grep -q 'puntero `ACTIVO`'
}

@test "propio de Yema D3: puerta.activo() None tras encender, sustituye obligatorio con puntero" {
  seccion 'D3' | grep -q 'puerta.activo()'
  seccion 'D3' | grep -q 'huella_politica'
  seccion 'D3' | grep -q 'enmienda'
  seccion 'D3' | grep -qi 'no se puede aprobar desde el estado activo'
}

@test "P1: las precondiciones de Yema van antes de consumir y un orden erróneo no gasta el recibo" {
  seccion 'D4' | grep -q 'antes de consumir'
  seccion 'D4' | grep -q 'R2.8'
  seccion 'D4' | grep -q 'no se consume'
  seccion 'D4' | grep -q 'sin cola'
}

@test "P1: --huella o id erróneos no escriben nada ni descartan el recibo" {
  seccion 'D4' | grep -q -- '--huella'
  grep -q 'huella errónea' "$SPEC"
  grep -q 'id erróneo' "$SPEC"
}

@test "P1: fallo tras consumir deja el recibo gastado (R2.8 manda) y ACTIVO intacto" {
  seccion 'D4' | grep -q 'fallo inyectado'
  seccion 'D4' | grep -q 'gastado'
  seccion 'D4' | grep -q 'ACTIVO'
}

@test "C-0009 y C-0010: tabla de resolución y OQ-2 abierta" {
  seccion 'D5' | grep -q 'C-0009'
  seccion 'D5' | grep -q 'C-0010'
  seccion 'D5' | grep -q 'C-0011'
  grep -q 'OQ-2' "$SPEC"
}

@test "D6: yema revocar y suspender siguen sin TTY; no hay reactivar" {
  seccion 'D6' | grep -q 'revocar'
  seccion 'D6' | grep -q 'suspender'
  seccion 'D6' | grep -q 'no existe «reactivar»'
}

@test "dependencias: R5 de SE-488 y AC-7 son precondición, no se reimplementan" {
  grep -q 'R5 de SE-488' "$SPEC"
  grep -q 'AC-7' "$SPEC"
  grep -q 'tipo `yema-contrato`' "$SPEC"
}

@test "revisión: núcleo de autoridad, TDD cruzado y PR que fusiona ella" {
  grep -q 'TDD cruzado' "$SPEC"
  grep -q 'SE-362' "$SPEC"
  grep -q 'fusiona la operadora' "$SPEC"
  grep -q 'Codex' "$SPEC"
}

@test "privacidad: sin rutas absolutas del equipo ni datos personales" {
  ! grep -qE '/home/[a-z]+' "$SPEC"
  ! grep -qE '[A-Za-z0-9._-]+@[A-Za-z0-9.-]+\.(com|es|org)' "$SPEC"
}

@test "casos negativos propios numerados y con AC que los cubre" {
  for n in 1 2 3 4 5 6 7 8; do grep -qE "^\| N$n \|" "$SPEC"; done
  grep -q 'Cada caso N1–N8' "$SPEC"
}
