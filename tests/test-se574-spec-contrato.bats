#!/usr/bin/env bats
# Contrato mínimo de la spec SE-574 mientras esté en PROPOSED: registro de estado,
# frontera de datos hacia la nube, coste sobre SE-557, origen de la excepción a la
# congelación y marca de lo no medido del adaptador agy.
# Se retira o actualiza al pasar a APPROVED.

setup() {
  set -uo pipefail
  TMP="$BATS_TEST_TMPDIR"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SPEC="$REPO_ROOT/docs/propuestas/SE-574-metaorquestacion-cli-externos.md"
  LOG="$REPO_ROOT/docs/propuestas/LOG.d/SE-574-PROPOSED.md"
}

frontmatter() { awk 'NR==1 && $0=="---"{f=1;next} f && $0=="---"{exit} f' "$SPEC"; }
seccion() { awk -v ini="$1" -v fin="$2" 'index($0,ini)==1{f=1} f && index($0,fin)==1{exit} f' "$SPEC"; }
configuracion() { seccion '### Configuration' '## Acceptance criteria'; }
criterio5() { grep -E '^5\. ' "$SPEC"; }
fase2() { grep -F '**Fase 2 — agy.**' "$SPEC"; }
fase3() { grep -F '**Fase 3 — cuota.**' "$SPEC"; }

# --- Registro de estado ---

@test "SE-574 tiene su registro PROPOSED en LOG.d con motivo" {
  [ -f "$LOG" ]
  run head -n 1 "$LOG"
  [ "$output" = "## 2026-12-19 SE-574 PROPOSED" ]
  run grep -cvE '^(## |[[:space:]]*$)' "$LOG"
  [ "$output" -ge 1 ]
}

@test "la vista de planificacion no da SE-574 sin registro" {
  run bash "$REPO_ROOT/scripts/roadmap.sh" validate
  [[ "$output" != *"sin registro en LOG.md: SE-574"* ]]
}

# --- Frontera de datos ---

@test "la salida a la nube es una lista cerrada: N1 y N2 condicionado" {
  run configuracion
  [[ "$output" == *"lista cerrada"* ]]
  [[ "$output" == *"N1, sin condición"* ]]
  [[ "$output" == *"N2, solo con autorización expresa"* ]]
  [[ "$output" == *"recibo"* ]]
  [[ "$output" == *"sin recibo válido bloquea"* ]]
}

@test "N3, N4 y N4b quedan vetados sin excepcion" {
  run configuracion
  [[ "$output" == *"N3, N4, N4b"*"bloquean siempre"* ]]
  [[ "$output" == *"ni autorización"* ]]
}

@test "el criterio 5 prueba N2 sin recibo, con recibo ajeno y N4b" {
  run criterio5
  [[ "$output" == *"N2 sin recibo"* ]]
  [[ "$output" == *"recibo de otro trabajo, proveedor o contenido"* ]]
  [[ "$output" == *"N4b"* ]]
}

@test "block: la regla permisiva que solo vetaba N3 y N4 es invalid" {
  run grep -q 'N3 y N4 nunca salen' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "block: ningun nivel N2 a N4b queda sin condicion (boundary N1)" {
  run grep -qE 'N(2|3|4|4b), sin condici' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "missing: clasificacion ausente o empty bloquea como la desconocida" {
  run configuracion
  [[ "$output" == *"clasificación ausente, desconocida o inválida bloquean siempre"* ]]
}

@test "invalid: la spec sin implementar no declara APPROVED ni IMPLEMENTED" {
  frontmatter > "$TMP/frontmatter"
  run grep -qE 'APPROVED|IMPLEMENTED' "$TMP/frontmatter" "$LOG"
  [ "$status" -ne 0 ]
}

@test "reject: la spec publica no lleva rutas personales (zero /home/)" {
  run grep -qE '/home/|@gmail' "$SPEC" "$LOG"
  [ "$status" -ne 0 ]
}

@test "empty: las secciones que se comprueban no estan vacias" {
  configuracion > "$TMP/configuracion"
  fase2 > "$TMP/fase2"
  fase3 > "$TMP/fase3"
  criterio5 > "$TMP/criterio5"
  [ -s "$TMP/configuracion" ]
  [ -s "$TMP/fase2" ]
  [ -s "$TMP/fase3" ]
  [ -s "$TMP/criterio5" ]
}

# --- Coste sobre SE-557 ---

@test "SE-574 declara SE-557 como relacionada" {
  frontmatter > "$TMP/frontmatter"
  run grep -q '^related_specs:.*SE-557' "$TMP/frontmatter"
  [ "$status" -eq 0 ]
}

@test "la fase 3 reutiliza el recibo de SE-557 y justifica las reservas" {
  run fase3
  [[ "$output" == *"SE-557-coste-por-cadena-con-procedencia.md"* ]]
  [[ "$output" == *"estimado"*"contrastado"*"desconocido"* ]]
  [[ "$output" == *"no crea otro recibo"* ]]
  [[ "$output" == *"descartó"*"reservas"* ]]
  [[ "$output" == *"despachos simultáneos"* ]]
  [[ "$output" == *"requiere aprobación"* ]]
}

# --- Origen de la excepcion a la congelacion ---

@test "la excepcion a la congelacion lleva origin y timeline fechados" {
  run frontmatter
  [[ "$output" == *'origin: "'*"2026-12-19"*"congelación"* ]]
  [[ "$output" == *"timeline:"* ]]
  [[ "$output" == *'learned: "2026-12-19"'* ]]
  [[ "$output" == *'value: "PROPOSED"'* ]]
}

@test "SE-574 dice que la excepcion aun no consta en el ROADMAP" {
  run seccion '## Objective' '## Principles affected'
  [[ "$output" == *"docs/ROADMAP.md"* ]]
  [[ "$output" == *"no consta"* ]]
}

# --- agy: observado frente a por confirmar ---

@test "la fase 2 fecha y versiona las opciones observadas de agy" {
  run fase2
  [[ "$output" == *"Observado en la ayuda de agy 1.6.1 (2026-12-22)"* ]]
  [[ "$output" == *'`--json-schema`'* ]]
}

@test "la fase 2 marca como por confirmar lo que no tiene salida versionada" {
  run fase2
  [[ "$output" == *"Por confirmar"*'`useG1Credits`'* ]]
  [[ "$output" == *"Por confirmar"*'`structured_output`'* ]]
  [[ "$output" == *"sin medir"* ]]
}
