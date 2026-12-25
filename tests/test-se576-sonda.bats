#!/usr/bin/env bats
# SE-576 (PROPOSED): sonda de AC-3 y AC-4. Regla de referencia, no el adaptador.
# Payloads: forma capturada del harness 2.1.354; textos e identificadores inventados.
# Ref: docs/research/20261224-se576-sonda-ac3-ac4.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DIR="$REPO_ROOT/tests/fixtures/se576-sonda"
  export HOME="$BATS_TEST_TMPDIR/home"
  ESTADO="$BATS_TEST_TMPDIR/estado"
  PEND="$DIR/pendientes.json"
  mkdir -p "$HOME" "$ESTADO"
}

teardown() {
  rm -rf "${BATS_TEST_TMPDIR:?}/home" "${BATS_TEST_TMPDIR:?}/estado"
}

# Payload capturado, con una modificación opcional de jq.
payload() { jq -c ".$1 | ${2:-.}" "$DIR/payloads.json"; }

pre() { payload "$1" "${2:-.}" | python3 -I "$DIR/regla.py" pre "$PEND" "$ESTADO"; }
post() { payload "$1" "${2:-.}" | python3 -I "$DIR/regla.py" post "$PEND" "$ESTADO"; }

# Pregunta mostrada y, después, respuesta: imprime lo que se registraría.
vuelta() {
  pre pre >/dev/null || return 1
  post "$1" "${2:-.}"
}

@test "AC-4: la respuesta Guardar del diálogo registra el texto mostrado, exacto" {
  run vuelta post_guardar
  [ "$status" -eq 0 ]
  [ "$output" = "Las propuestas de cambio se agrupan" ]
}

@test "AC-2 negativo: No guardar y Ahora no no registran nada" {
  run vuelta post_no_guardar
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run vuelta post_guardar '.tool_response.answers |= map_values("Ahora no")'
  [ -z "$output" ]
}

@test "AC-2 negativo: el cierre por tiempo no registra nada" {
  run vuelta post_tiempo_agotado
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run vuelta post_guardar '.tool_response.afkTimeoutMs = 60000'
  [ -z "$output" ]
}

@test "AC-4 negativo: el modelo rellena la respuesta en su llamada y se bloquea" {
  run pre pre_modelo_rellena
  [ "$status" -eq 2 ]
  [[ "$output" == *"campos que solo pone"* ]]
  run pre pre '.tool_input.annotations = {"x": {"notes": "guardar"}}'
  [ "$status" -eq 2 ]
}

@test "AC-3 negativo: un carácter distinto en la pregunta se bloquea" {
  run pre pre '.tool_input.questions[0].question |= sub("agrupan"; "agrupen")'
  [ "$status" -eq 2 ]
  run post post_guardar
  [ -z "$output" ]
}

@test "AC-3 negativo: cambiar opciones, descripciones o añadir vista previa se bloquea" {
  run pre pre '.tool_input.questions[0].options[1].description = "Se guarda igual"'
  [ "$status" -eq 2 ]
  run pre pre '.tool_input.questions[0].options[0].preview = "otro texto"'
  [ "$status" -eq 2 ]
  run pre pre '.tool_input.questions[0].multiSelect = true'
  [ "$status" -eq 2 ]
  [[ "$output" == *"no coincide"* ]]
}

@test "AC-3 negativo: un pendiente con caracteres invisibles no se pregunta" {
  PEND="$BATS_TEST_TMPDIR/pendientes.json"
  printf '[{"texto": "Las propuestas\\u202e de cambio se agrupan"}]' >"$PEND"
  run pre pre '.tool_input.questions[0].question = "¿Guardo esto? «Las propuestas\u202e de cambio se agrupan»"'
  [ "$status" -eq 2 ]
  [[ "$output" == *"invisible"* ]]
}

@test "AC-3 negativo: si el texto cambia entre la comprobación y la respuesta no se registra" {
  run vuelta post_guardar '.tool_response.questions[0].question |= sub("cambio"; "cambios")
    | .tool_response.answers = {(.tool_response.questions[0].question): "Guardar"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "repetición negativa: la misma respuesta solo vale una vez" {
  run vuelta post_guardar
  [ -n "$output" ]
  run post post_guardar
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "repetición negativa: sin pregunta previa o de otra sesión no se registra" {
  run post post_guardar
  [ -z "$output" ]
  pre pre
  run post post_guardar '.session_id = "otra-sesion"'
  [ -z "$output" ]
}

@test "negativo: una nota junto a Guardar es una corrección, no un visto bueno" {
  run vuelta post_guardar '.tool_response.annotations = {"x": {"notes": "pero cambia una cosa"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "negativo: una entrada rota o vacía falla sin registrar" {
  run bash -c "echo 'no es json' | python3 -I '$DIR/regla.py' post '$PEND' '$ESTADO'"
  [ "$status" -eq 1 ]
  run bash -c "printf '' | python3 -I '$DIR/regla.py' pre '$PEND' '$ESTADO'"
  [ "$status" -ne 0 ]
}

# Escribe un fichero de pendientes propio del test con un texto (escapes JSON) y arma la
# pregunta canónica que le corresponde.
pregunta_de() {
  PEND="$BATS_TEST_TMPDIR/pendientes-propios.json"
  printf '[{"texto": "%s", "origen": "lo que decidiste hoy"}]' "$1" >"$PEND"
  payload pre | jq -c --arg q "$(printf '"¿Guardo esto? «%s». Sale de lo que decidiste hoy."' "$1" | jq -r .)" \
    '.tool_input.questions[0].question = $q' | python3 -I "$DIR/regla.py" pre "$PEND" "$ESTADO"
}

@test "negativo boundary: invisibles fuera de la categoría C bloquean la pregunta" {
  local c
  for c in '\u3164' '\u2800' '\u2028' '\u00a0' '\u034f' '\ufe0f' '\u200b' '\u115f'; do
    run pregunta_de "Las propuestas${c} de cambio"
    echo "caso $c: $status $output"
    [ "$status" -eq 2 ]
    [[ "$output" == *"invisible"* ]]
  done
}

@test "boundary: el texto castellano con tildes, comillas y signos se admite" {
  run pregunta_de 'Año 2027: ¿qué pingüino? ¡Sí! «él» — 25 € (50%) “así”…'
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "empty: si los pendientes desaparecen tras la pregunta, el Guardar no se pierde" {
  PEND="$BATS_TEST_TMPDIR/pendientes-propios.json"
  cp "$DIR/pendientes.json" "$PEND"
  pre pre
  printf '' >"$PEND"
  run post post_guardar
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "Las propuestas de cambio se agrupan" ]
}

@test "repetición negativa: misma sesión y otro tool_use_id no registra" {
  pre pre
  run post post_guardar '.tool_use_id = "toolu_otro"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "negativo: fallo cerrado, pre ante una entrada rota o empty sale con 2" {
  run bash -c "printf '' | python3 -I '$DIR/regla.py' pre '$PEND' '$ESTADO'"
  [ "$status" -eq 2 ]
  run bash -c "echo 'no es json' | python3 -I '$DIR/regla.py' pre '$PEND' '$ESTADO'"
  [ "$status" -eq 2 ]
  PEND="$BATS_TEST_TMPDIR/nonexistent.json"
  run pre pre
  [ "$status" -eq 2 ]
}

@test "negativo: una pregunta repetida en la misma tanda se bloquea" {
  run pre pre '.tool_input.questions += .tool_input.questions'
  [ "$status" -eq 2 ]
  [[ "$output" == *"repetida"* ]]
}

@test "negativo: zero preguntas se bloquea" {
  run pre pre '.tool_input.questions = []'
  [ "$status" -eq 2 ]
}

@test "negativo: una respuesta a una pregunta no mostrada no registra nada" {
  run vuelta post_guardar '.tool_response.answers["¿Guardo esto? «Otra»"] = "Guardar"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "negativo: otra herramienta no se bloquea en pre ni registra en post" {
  run pre pre '.tool_name = "Bash" | .tool_input = {"command": "true"}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  pre pre
  run post post_guardar '.tool_name = "OtraHerramienta"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "informe: el titular dice GO condicionado, como el resto del informe" {
  run sed -n '/^## Conclusión/,/^## Cómo/p' "$REPO_ROOT/docs/research/20261224-se576-sonda-ac3-ac4.md"
  [[ "$output" == *"**GO condicionado para S1 con la opción A**"* ]]
  [[ "$output" != *"**GO para S1"* ]]
}

@test "spec: AC-2 y AC-3 llevan la redacción que pide la sonda" {
  local spec="$REPO_ROOT/docs/specs/SE-576-cortex-memoria-de-savia.spec.md" fila
  fila="$(grep -m1 '^| AC-2 ' "$spec")"
  [[ "$fila" == *'`claude -p`'* ]]
  [[ "$fila" == *"conducida por un programa"* ]]
  fila="$(grep -m1 '^| AC-3 ' "$spec")"
  [[ "$fila" == *"descripciones"* ]]
  [[ "$fila" == *"vista previa"* ]]
  [[ "$fila" == *"caracteres permitidos"* ]]
}

@test "límite declarado: la regla no distingue a la persona de otro emisor del mismo payload" {
  run vuelta post_sin_persona
  [ "$status" -eq 0 ]
  [ "$output" = "Las propuestas de cambio se agrupan" ]
  grep -qi 'no autentica' "$REPO_ROOT/docs/research/20261224-se576-sonda-ac3-ac4.md"
}

@test "datos publicados: sin rutas personales ni transcripciones en los payloads" {
  run grep -E '/home/|/tmp/|transcript_path' "$DIR/payloads.json"
  [ "$status" -ne 0 ]
}

# Objeto canónico: el bloque JSON de la spec y el que construye la regla.
ORIGEN="lo que decidiste hoy"

# Hace la vuelta completa con un texto y el origen detrás; imprime lo que se registraría.
con_origen() {
  local texto="$1" q
  PEND="$BATS_TEST_TMPDIR/pendientes-propios.json"
  jq -nc --arg t "$texto" --arg o "$ORIGEN" '[{texto: $t, origen: $o}]' >"$PEND"
  q="¿Guardo esto? «${texto}». Sale de ${ORIGEN}."
  payload pre | jq -c --arg q "$q" '.tool_input.questions[0].question = $q' |
    python3 -I "$DIR/regla.py" pre "$PEND" "$ESTADO" || return 1
  post post_guardar ".tool_response.questions[0].question = $(jq -nc --arg q "$q" '$q')
    | .tool_response.answers = {(.tool_response.questions[0].question): \"Guardar\"}"
}

@test "R3-2: el objeto canónico de la spec es el que compara la regla" {
  local spec="$REPO_ROOT/docs/specs/SE-576-cortex-memoria-de-savia.spec.md"
  sed -n "/^### El objeto canónico/,/^### /p" "$spec" | sed -n "/^.\{3\}json$/,/^.\{3\}$/p" |
    sed "1d;\$d" >"$BATS_TEST_TMPDIR/canonica.json"
  run python3 -I -c 'import importlib.util, json, sys
s = importlib.util.spec_from_file_location("regla", sys.argv[1])
m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if m.canonica("TEXTO", "ORIGEN") == json.load(open(sys.argv[2], encoding="utf-8")) else 1)' \
    "$DIR/regla.py" "$BATS_TEST_TMPDIR/canonica.json"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "R3-2 negativo: la pregunta sin el origen detrás de la frase se bloquea" {
  run pre pre '.tool_input.questions[0].question = "¿Guardo esto? «Las propuestas de cambio se agrupan»"'
  [ "$status" -eq 2 ]
  [[ "$output" == *"no coincide"* ]]
}

@test "R3-2: con el origen detrás se registra solo el texto, también si lleva comillas" {
  run con_origen "La carpeta «actas». Sale de ahí lo publicado"
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$output" = "La carpeta «actas». Sale de ahí lo publicado" ]
}

@test "R3-2 negativo: un origen con comillas angulares o invisibles no se pregunta" {
  local origen
  for origen in "lo que decidiste». Sale de otro sitio" $'lo que\u200bdecidiste'; do
    ORIGEN="$origen"
    run con_origen "Las actas se cierran"
    echo "$output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"origen"* ]]
  done
}
