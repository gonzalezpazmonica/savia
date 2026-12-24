#!/usr/bin/env bats
# LINT DE REDACCIÓN de los rediseños propuestos (SE-498 F3, SE-514 S2, SE-515 S3-S4), PR #1620.
# Anclas de coherencia del texto (grep de literales): no verifican ninguna propiedad de seguridad
# ni de comportamiento del diseño.
# Cada ausencia exige que el fichero exista (grep sale 1, no 2). Las comprobaciones que lo
# indican se ejecutan además sobre una copia mutada que reintroduce el defecto (debe fallar).

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
S514="$REPO_ROOT/docs/specs/SE-514-atencion-humana-cola-unica.spec.md"
S498="$REPO_ROOT/docs/specs/SE-498-global-stop-cross-executor-revocation.spec.md"
S515="$REPO_ROOT/docs/specs/SE-515-aprendizaje-aplicado-obligacion-comprobada.spec.md"
CHG="$REPO_ROOT/CHANGELOG.d/rediseno-fases-aparcadas.md"

# absent <patron> <fichero>: el fichero existe y el patrón (fijo) no aparece (grep sale 1, no 2).
absent() {
  [ -f "$2" ] || return 2
  grep -qF -- "$1" "$2" && return 1
  return 0
}

# historico_ok <spec>: la frase exige el histórico sin manifiesto archivado, con MERGED.
historico_ok() {
  grep -qF 'anterior a F3a (sin `manifest.json` archivado) con `MERGED`' "$1"
}

# changelog_ok <fichero>: sin cabeceras de sección en el cuerpo.
changelog_ok() {
  [ -f "$1" ] || return 2
  grep -q '^### ' "$1" && return 1
  return 0
}

# ac14_ok <spec>: AC-14 no puede exigir un «id nuevo» si el id es determinista.
ac14_ok() {
  if grep -q 'un `id` nuevo sí crea otra' "$1"; then return 1; fi
  grep -q 'reemplaza la entrada caducada' "$1"
}

@test "SE-514 AC-14: el id determinista reemplaza la entrada caducada" {
  run ac14_ok "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514 AC-14 negativo: la redacción contradictoria se detecta" {
  m="$BATS_TEST_TMPDIR/s.md"
  sed 's/la misma pregunta (mismo `id`) reemplaza la entrada caducada/un `id` nuevo sí crea otra; reemplaza la entrada caducada/' "$S514" > "$m"
  run cmp -s "$S514" "$m"
  [ "$status" -eq 1 ]
  run ac14_ok "$m"
  [ "$status" -eq 1 ]
}

@test "SE-514: el hash del id es completo y se compara el asunto normalizado" {
  grep -q 'hash completo (sha256)' "$S514"
  grep -q 'asunto normalizado completo' "$S514"
  run absent 'hash corto de `asunto`' "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514: AC-3 no figura como «sin cambios»" {
  run absent 'AC-3 a AC-8 sin cambios' "$S514"
  [ "$status" -eq 0 ]
  m="$BATS_TEST_TMPDIR/s.md"
  { cat "$S514"; printf 'AC-3 a AC-8 sin cambios\n'; } > "$m"
  run absent 'AC-3 a AC-8 sin cambios' "$m"
  [ "$status" -eq 1 ]
  run absent 'x' "$BATS_TEST_TMPDIR/no-existe.md"
  [ "$status" -eq 2 ]
}

@test "SE-498 AC-1': variante (c) sin «siguiente PR» y primera check antes de reservar" {
  grep -q 'En (c) no hay «siguiente PR»' "$S498"
  grep -q 'si corta, la reserva no llega a existir' "$S498"
  run absent 'la reserva aún no existe o ya está `submitted`' "$S498"
  [ "$status" -eq 0 ]
}

@test "SE-498 R5: release con contexto del digest y digest comparado por prefijo y completo" {
  grep -q 'Sin `SAVIA_GH_REPO`, `pr_state` resolvería' "$S498"
  grep -q 'responde `none` con exit 0 —falso éxito—' "$S498"
  grep -q 'compara por prefijo de 12 caracteres con el `digest` completo' "$S498"
}

@test "SE-498: F3b declara su dependencia de F3a por AC-4" {
  grep -q 'F3b depende de F3a porque AC-4' "$S498"
}

@test "SE-515 S4: declara el límite del recibo sin firma y la enmienda pendiente a S2" {
  grep -q 'sha256 sin clave' "$S515"
  grep -q 'Enmienda a S2 pendiente' "$S515"
  grep -q 'declarado `NOT_GUARANTEED`' "$S515"
}

@test "changelog: solo viñetas, sin cabecera de sección en el cuerpo" {
  run changelog_ok "$CHG"
  [ "$status" -eq 0 ]
  grep -q '^version_bump: patch' "$CHG"
}

@test "changelog negativo: el mismo chequeo rechaza una copia con cabecera en el cuerpo" {
  m="$BATS_TEST_TMPDIR/c.md"
  { cat "$CHG"; printf '\n### Changed\n'; } > "$m"
  run changelog_ok "$m"
  [ "$status" -eq 1 ]
}

@test "SE-498 R5: el histórico closed+MERGED no exige manifiesto archivado" {
  grep -q 'no\*\* exige el manifiesto archivado' "$S498"
  run historico_ok "$S498"
  [ "$status" -eq 0 ]
  m="$BATS_TEST_TMPDIR/s498.md"
  sed 's/anterior a F3a (sin `manifest.json` archivado) con `MERGED`/anterior a F3a con `MERGED`/' "$S498" > "$m"
  run cmp -s "$S498" "$m"
  [ "$status" -eq 1 ]
  run historico_ok "$m"
  [ "$status" -eq 1 ]
}

@test "SE-498 R8/AC-1': el release de la segunda check borra también el .head" {
  grep -q 'borra `pr.merge__<N>.head` (como `:680`)' "$S498"
  grep -q 'su `.head` borrado' "$S498"
}

@test "SE-514 AC-14: respuesta tardía y pregunta ya respondida definidas" {
  grep -q 'Respuesta tardía' "$S514"
  grep -q 'Pregunta ya respondida' "$S514"
  grep -q 'el `asked_at` de la respuesta no es el de la entrada vigente' "$S514"
  m="$BATS_TEST_TMPDIR/s.md"
  sed 's/\*\*Respuesta tardía:\*\*/**Otra cosa:**/' "$S514" > "$m"
  run grep -q 'Respuesta tardía' "$m"
  [ "$status" -eq 1 ]
}

@test "SE-515 S4: dueño de la integridad de los campos del recibo y AC de recibo forjado" {
  grep -q 'Quién verifica los campos nuevos' "$S515"
  grep -q 'AC-14′ (nuevo)' "$S515"
  grep -q 'HA-1' "$S515"
}

@test "SE-514 S2: Contestar exige aprobación auténtica y hay AC de auto-respuesta" {
  grep -q 'solo la acepta con una aprobación auténtica de la operadora (SE-488' "$S514"
  grep -q 'AC-15 — Auto-respuesta rechazada' "$S514"
  m="$BATS_TEST_TMPDIR/s.md"
  sed 's/solo la acepta con una aprobación auténtica de la operadora/la acepta/' "$S514" > "$m"
  run grep -q 'solo la acepta con una aprobación auténtica de la operadora' "$m"
  [ "$status" -eq 1 ]
}

@test "SE-514 S2: el estado visible se deriva, no se guarda" {
  run absent 'Pone `activity_state` en `waiting_input`' "$S514"
  [ "$status" -eq 0 ]
  grep -q 'No guarda `activity_state`' "$S514"
}

@test "SE-515: D3(a) condicionada a la enmienda a S2 y firma con clave precondición de S4" {
  grep -q 'condicionada a la enmienda a S2' "$S515"
  grep -q 'precondición de S4' "$S515"
}

# Pulse (SE-518 S1) ya publica peticiones.json: ningún documento de SE-514 puede negarlo.
RATT="$REPO_ROOT/projects/soul-continuity/src/attention/README.md"

# Ancla en código: Pulse emite AVISO_RUN y escribe peticiones.json.
pulse_publica() {
  grep -qF '"fuente": "AVISO_RUN"' "$REPO_ROOT/projects/pulse/pulse/events.py" &&
    grep -qF 'PETICIONES = "peticiones.json"' "$REPO_ROOT/projects/pulse/pulse/events.py"
}

# pulse_spec_ok <spec>
pulse_spec_ok() {
  absent 'ningún script del repo lo escribe hoy' "$1" &&
    absent 'hoy no existe' "$1" &&
    grep -qF 'projects/pulse/pulse/events.py' "$1" &&
    grep -qF 'sin versión, permiso ni respuesta' "$1"
}

# pulse_readme_ok <readme>
pulse_readme_ok() {
  absent 'las otras cuatro fuentes aún no tienen productor' "$1" &&
    grep -qF 'projects/pulse' "$1" && grep -qF 'AVISO_RUN' "$1"
}

@test "SE-514: la spec reconoce que Pulse ya publica peticiones.json" {
  pulse_publica
  run pulse_spec_ok "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: volver a negar el productor de peticiones.json se detecta" {
  for frase in 'ningún script del repo lo escribe hoy' 'hoy no existe'; do
    m="$BATS_TEST_TMPDIR/s.md"
    { cat "$S514"; printf '%s\n' "$frase"; } > "$m"
    run pulse_spec_ok "$m"
    [ "$status" -eq 1 ]
  done
}

@test "SE-514: el README de la cola nombra a Pulse como productor de AVISO_RUN" {
  pulse_publica
  run pulse_readme_ok "$RATT"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: un README que niega el productor se detecta" {
  m="$BATS_TEST_TMPDIR/r.md"
  { cat "$RATT"; printf 'las otras cuatro fuentes aún no tienen productor\n'; } > "$m"
  run pulse_readme_ok "$m"
  [ "$status" -eq 1 ]
}

# pulse inbox como sustituto de la cola: evaluado en la decisión y en el criterio de retirada.
# inbox_ok <spec>
inbox_ok() {
  grep -qF '¿Sustituye `pulse inbox` a la cola?' "$1" &&
    grep -qF '`inbox_text` (`projects/pulse/pulse/backup.py`)' "$1" &&
    grep -F -- '- **Una cola, no una bandeja nueva.**' "$1" | grep -qF 'pulse inbox' &&
    grep -qF -- '- **D6 — `pulse inbox` frente a la cola.**' "$1"
}

@test "SE-514: la decisión y el criterio de retirada evalúan pulse inbox" {
  grep -qF 'def inbox_text' "$REPO_ROOT/projects/pulse/pulse/backup.py"
  run inbox_ok "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: un criterio de retirada sin pulse inbox se detecta" {
  m="$BATS_TEST_TMPDIR/s.md"
  sed '/^- \*\*Una cola, no una bandeja nueva\.\*\*/s/pulse inbox/otra cosa/g' "$S514" > "$m"
  run cmp -s "$S514" "$m"
  [ "$status" -eq 1 ]
  run inbox_ok "$m"
  [ "$status" -eq 1 ]
}

# Fuentes que Pulse emite de verdad, leídas del código: la spec y el README no pueden negar ninguna.
# pulse_fuentes <dir-de-pulse>
pulse_fuentes() {
  grep -ohE '"fuente": "[A-Z_]+"' "$1"/*.py | cut -d'"' -f4 | sort -u
}

# fuentes_ok <dir-de-pulse> <spec> <readme>
fuentes_ok() {
  local f fuentes fila con sin tabla readme
  fuentes="$(pulse_fuentes "$1")"
  [ -n "$fuentes" ] || return 2
  fila="$(grep -F '| Las siete fuentes |' "$2")" || return 1
  grep -qF 'Sin productor:' <<<"$fila" || return 1
  con="${fila%%Sin productor:*}"
  sin="${fila#*Sin productor:}"
  sin="${sin%%|*}"
  tabla="$(grep -F '| Peticiones de Pulse (SE-518 S1) |' "$2")" || return 1
  readme="$(grep -F 'Sin adaptador no significa sin productor' "$3")" || return 1
  for f in $fuentes; do
    grep -qF "\`$f\`" <<<"$con" || return 1
    grep -qF "\`$f\`" <<<"$sin" && return 1
    grep -qF "\`$f\`" <<<"$tabla" || return 1
    grep -qF "\`$f\`" <<<"$readme" || return 1
  done
  absent 'solo lleva avisos de runs' "$2" && absent 'hoy solo con fuente' "$2"
}

@test "SE-514: la spec y el README nombran cada fuente que Pulse emite" {
  [ "$(pulse_fuentes "$REPO_ROOT/projects/pulse/pulse" | wc -l)" -ge 2 ]
  run fuentes_ok "$REPO_ROOT/projects/pulse/pulse" "$S514" "$RATT"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: un productor nuevo en Pulse que la spec niega se detecta" {
  d="$BATS_TEST_TMPDIR/pulse"
  mkdir -p "$d"
  cp "$REPO_ROOT"/projects/pulse/pulse/*.py "$d/"
  printf 'x = {"fuente": "PR_REVISION"}\n' > "$d/nuevo.py"
  run fuentes_ok "$d" "$S514" "$RATT"
  [ "$status" -eq 1 ]
}

# Las citas al código de Pulse van por nombre: los números de línea se desplazan con cada cambio.
# citas_ok <spec>
citas_ok() {
  [ -f "$1" ] || return 2
  grep -qE '(backup|events|nocturna|cli)\.py:[0-9]+|peticiones\.schema\.json:[0-9]+' "$1" && return 1
  grep -qF '`inbox_text` (`projects/pulse/pulse/backup.py`)' "$1"
}

@test "SE-514: la spec cita el código de Pulse por nombre, no por línea" {
  run citas_ok "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: una cita a Pulse por línea se detecta" {
  m="$BATS_TEST_TMPDIR/s.md"
  { cat "$S514"; printf 'ver `backup.py:180`\n'; } > "$m"
  run citas_ok "$m"
  [ "$status" -eq 1 ]
}

# D6.c retira la vista S1: la opción declara lo que se pierde.
# perdida_ok <spec>
perdida_ok() {
  local d6 x
  d6="$(grep -F -- '- **D6 — ' "$1")" || return 1
  d6="${d6#*(c)}"
  for x in 'tres de las siete fuentes' 'tarjeta de aprobación' 'Soul' 'relevo nocturno' 'Esperan algo de ti' 'AC-2'; do
    grep -qF -- "$x" <<<"$d6" || return 1
  done
}

@test "SE-514: la opción D6.c declara las fuentes que se pierden y AC-2" {
  run perdida_ok "$S514"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: D6.c sin la pérdida de AC-2 se detecta" {
  m="$BATS_TEST_TMPDIR/s.md"
  sed '/^- \*\*D6 — /s/AC-2/AC-x/g' "$S514" > "$m"
  run perdida_ok "$m"
  [ "$status" -eq 1 ]
}

# Fuentes sin adaptador = siete menos los adaptadores de*() de la cola.
# adaptadores_ok <spec> <readme>
adaptadores_ok() {
  local a="$REPO_ROOT/projects/soul-continuity/src/attention" n
  n="$(cat "$a/cola.ts" "$a/preguntas.ts" | grep -cE '^export function de(BandejaSoul|RelevoNocturno|PrsEnRevision|PreguntasAgentes)\(')"
  [ "$n" -eq 4 ] || return 2
  grep -qF 'las otras tres fuentes no tienen adaptador propio' "$2" || return 1
  grep -F '| Las siete fuentes |' "$1" | grep -qF 'dePreguntasAgentes'
}

@test "SE-514: README y spec cuentan los cuatro adaptadores de la cola" {
  run adaptadores_ok "$S514" "$RATT"
  [ "$status" -eq 0 ]
}

@test "SE-514 negativo: un README que cuenta cuatro fuentes sin adaptador se detecta" {
  m="$BATS_TEST_TMPDIR/r.md"
  sed 's/las otras tres fuentes/las otras cuatro fuentes/' "$RATT" > "$m"
  run adaptadores_ok "$S514" "$m"
  [ "$status" -eq 1 ]
}
