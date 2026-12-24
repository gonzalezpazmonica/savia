#!/usr/bin/env bats
# SE-576 S1: proponer, preguntar, guardar solo con el sí recogido por el harness y leer.
# Cortex sintético, datos inventados, HOME temporal. Ningún caso se salta.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ADAPTER="$REPO_ROOT/scripts/cortex-memory.py"
  export HOME="$BATS_TEST_TMPDIR/home"
  export CLAUDE_CODE_ENTRYPOINT=cli
  export CLAUDE_CODE_EXECPATH="/opt/claude/versions/2.1.354"
  unset AI_AGENT
  STATE="$HOME/.savia/cortex-memory"
  export CORTEX_FALSO_MODO="$BATS_TEST_TMPDIR/modo"
  DB="$STATE/cortex.sqlite"
  mkdir -p "$STATE" "$BATS_TEST_TMPDIR/bin"
  FAKE_NODE="$BATS_TEST_TMPDIR/bin/node"
  fake_node v22.23.2
  config true
  TEXTO="Las propuestas de cambio se agrupan"
}

teardown() {
  rm -rf "${BATS_TEST_TMPDIR:?}/home" "${BATS_TEST_TMPDIR:?}/bin"
}

# Un "node" que dice su versión y ejecuta el Cortex sintético saltándose las opciones.
fake_node() {
  cat >"$FAKE_NODE" <<EOF
#!/usr/bin/env bash
[[ "\$1" == --version ]] && { echo "$1"; exit 0; }
while [[ "\$1" == --* ]]; do shift; done
shift
exec python3 "$REPO_ROOT/tests/fixtures/se576-s1/cortex-sintetico.py" "\$@"
EOF
  chmod +x "$FAKE_NODE"
  : >"$BATS_TEST_TMPDIR/bin/cli.ts"
}

config() {
  cat >"$STATE/config.json" <<EOF
{"enabled": $1, "cli": "$BATS_TEST_TMPDIR/bin/cli.ts", "node": "$FAKE_NODE", "versiones": ["2.1.354"]}
EOF
}

modo() { echo "$1" >"$CORTEX_FALSO_MODO"; }

# hook <nombre> <json>. Los .sh de los hooks ejecutan exactamente esta orden.
hook() { run bash -c 'printf %s "$3" | python3 "$1" hook "$2"' _ "$ADAPTER" "$1" "$2"; }

propose() { run python3 "$ADAPTER" propose --texto "$1" --origen "${2:-lo que decidiste hoy}"; }

# evento <pre|post> <sesion> <tool_use_id> <respuestas separadas por coma|-> <texto...>
evento() {
  python3 - "$@" <<'PY'
import json, sys
tipo, sesion, uso, respuesta, *textos = sys.argv[1:]
def q(t):
    return {"question": f"¿Guardo esto? «{t}». Sale de lo que decidiste hoy.", "header": "Memoria",
            "options": [{"label": "Guardar", "description": "Queda en tu memoria"},
                        {"label": "No guardar", "description": "Borro la frase y no te la vuelvo a proponer igual"},
                        {"label": "Ahora no", "description": "No guardo nada; te lo pregunto otro día"}],
            "multiSelect": False}
preguntas = [q(t) for t in textos]
p = {"session_id": sesion, "tool_use_id": uso, "tool_name": "AskUserQuestion", "permission_mode": "default",
     "tool_input": {"questions": preguntas}}
if tipo == "post":
    respuestas = {} if respuesta == "-" else {x["question"]: r for x, r in zip(preguntas, respuesta.split(","))}
    p["hook_event_name"] = "PostToolUse"
    p["tool_response"] = {"questions": preguntas, "answers": respuestas}
else:
    p["hook_event_name"] = "PreToolUse"
print(json.dumps(p, ensure_ascii=False))
PY
}

# mensaje <sesion> <texto>
mensaje() {
  hook prompt "$(python3 -c 'import json,sys;print(json.dumps({"session_id":sys.argv[1],"prompt":sys.argv[2],"hook_event_name":"UserPromptSubmit"}))' "$1" "$2")"
}

lista() { mensaje "${1:-sesion-nueva}" "¿qué recuerdas?"; }

# Número de registros vigentes en el Cortex sintético.
vigentes() {
  python3 -c 'import json,os,sys;p=sys.argv[1];print(sum(r["version"]==1 for r in json.load(open(p))["records"]) if os.path.exists(p) else 0)' "$DB"
}

# Propone, pregunta y contesta. ciclo <sesion> <uso> <respuesta> <texto>
ciclo() {
  propose "$4"
  hook ask-pre "$(evento pre "$1" "$2" - "$4")"
  [ "$status" -eq 0 ]
  hook ask-post "$(evento post "$1" "$2" "$3" "$4")"
}

otro_dia() {
  python3 - "$STATE/estado.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    e = json.load(f)
e["tanda"] = "2000-01-01"
with open(sys.argv[1], "w") as f:
    json.dump(e, f)
PY
}

@test "AC-1: lo aprobado sale en una sesión nueva, 10 de 10" {
  local i
  for i in $(seq 1 10); do
    ciclo "s-$i" "u-$i" Guardar "Regla inventada numero $i"
    [[ "$output" == *"Guardado. Es el recuerdo $i."* ]]
    lista "otra-$i"
    [[ "$output" == *"Regla inventada numero $i"* ]]
    otro_dia
  done
  [ "$(vigentes)" -eq 10 ]
}

@test "AC-4: el texto registrado es el mostrado y la respuesta la del harness" {
  ciclo s1 u1 Guardar "$TEXTO"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"systemMessage"'* ]]
  [[ "$output" == *"Guardado. Es el recuerdo 1."* ]]
  lista
  [[ "$output" == *"1. «$TEXTO»."* ]]
  [[ "$output" == *"Lo aprobaste el 24 de diciembre."* ]]
  [[ "$output" == *'"block"'* ]]
}

@test "AC-2 negativo: no guardar, ahora no, sin respuesta y tiempo agotado no escriben" {
  local r
  for r in "No guardar" "Ahora no" "-" "texto libre"; do
    ciclo "s-$r" "u-$r" "$r" "Regla $r"
    [ "$(vigentes)" -eq 0 ]
    otro_dia
  done
  propose "Regla con tiempo"
  hook ask-pre "$(evento pre s9 u9 - "Regla con tiempo")"
  local p
  p="$(evento post s9 u9 Guardar "Regla con tiempo" | python3 -c 'import json,sys;d=json.load(sys.stdin);d["tool_response"]["afkTimeoutMs"]=60000;print(json.dumps(d))')"
  hook ask-post "$p"
  [ "$(vigentes)" -eq 0 ]
}

@test "AC-2/AC-22 negativo: claude -p, subagente y entrada desconocida no preguntan ni escriben" {
  propose "$TEXTO"
  local punto
  for punto in sdk-cli sdk-ts claude-desktop ""; do
    CLAUDE_CODE_ENTRYPOINT="$punto" hook ask-pre "$(evento pre s1 "u-$punto" - "$TEXTO")"
    [ "$status" -eq 2 ]
    CLAUDE_CODE_ENTRYPOINT="$punto" hook ask-post "$(evento post s1 "u-$punto" Guardar "$TEXTO")"
    [ "$(vigentes)" -eq 0 ]
  done
  hook ask-pre "$(evento pre s1 u2 - "$TEXTO" | python3 -c 'import json,sys;d=json.load(sys.stdin);d["agent_id"]="a1";print(json.dumps(d))')"
  [ "$status" -eq 2 ]
  CLAUDE_CODE_ENTRYPOINT=sdk-cli hook stop '{"session_id":"s1","stop_hook_active":false}'
  [ -z "$output" ]
}

@test "AC-3 negativo: un carácter distinto en texto, cabecera, opción o extra bloquea" {
  propose "$TEXTO"
  local cambio p
  for cambio in 'q["question"]+="."' 'q["header"]="Memoria "' 'q["options"][0]["description"]+="!"' \
    'q["multiSelect"]=True' 'q["options"][0]["preview"]="x"' 'd["tool_input"]["answers"]={}' \
    'd["tool_input"]["questions"].append(dict(q,header="Otra",question="¿Seguimos?"))'; do
    p="$(evento pre s1 u1 - "$TEXTO" | python3 -c 'import json,sys;d=json.load(sys.stdin);q=d["tool_input"]["questions"][0];exec(sys.argv[1]);print(json.dumps(d))' "$cambio")"
    hook ask-pre "$p"
    [ "$status" -eq 2 ]
  done
  [ "$(vigentes)" -eq 0 ]
}

@test "AC-3 negativo: un pendiente escrito a mano con un carácter invisible bloquea" {
  propose "$TEXTO"
  python3 - "$STATE/estado.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    e = json.load(f)
e["pendientes"][0]["texto"] += "\u200b"
with open(sys.argv[1], "w") as f:
    json.dump(e, f)
PY
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO$(printf '\u200b')")"
  [ "$status" -eq 2 ]
}

@test "una pregunta que no es de memoria pasa sin cambios por los dos hooks" {
  local p='{"session_id":"s","tool_use_id":"u","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"¿Qué rama?","header":"Rama","options":[{"label":"main"},{"label":"otra"}],"multiSelect":false}]}}'
  hook ask-pre "$p"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  hook ask-post "$p"
  [ -z "$output" ]
}

@test "AC-18 negativo: otra sesión, otro texto, otra llamada o sin pregunta previa no escriben" {
  propose "$TEXTO"
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [ "$(vigentes)" -eq 0 ]
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  hook ask-post "$(evento post s2 u1 Guardar "$TEXTO")"
  hook ask-post "$(evento post s1 u2 Guardar "$TEXTO")"
  [ "$(vigentes)" -eq 0 ]
  hook ask-post "$(evento post s1 u1 Guardar "Otro texto distinto")"
  [ "$(vigentes)" -eq 0 ]
  # Esa pregunta ya se consumió: el sí correcto, tarde, tampoco vale.
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [ "$(vigentes)" -eq 0 ]
}

@test "AC-18 negativo: el mismo sí repetido escribe una sola vez" {
  ciclo s1 u1 Guardar "$TEXTO"
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [ -z "$output" ]
  [ "$(vigentes)" -eq 1 ]
}

@test "AC-5 negativo: una herramienta MCP con forma de sí no cambia los registros" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  local p
  p="$(evento post s1 u1 Guardar "$TEXTO" | sed 's/"AskUserQuestion"/"mcp__cortex__cortex_search"/')"
  hook ask-post "$p"
  [ -z "$output" ]
  [ "$(vigentes)" -eq 0 ]
}

@test "AC-7 negativo: secretos y datos identificables no llegan a proponerse" {
  # Valores inventados compuestos al ejecutar: el fichero no contiene ninguno.
  local t k16 k36
  k16="$(printf 'Q%.0s' $(seq 1 16))"
  k36="$(printf 'q%.0s' $(seq 1 36))"
  for t in "La llave es AKI""A$k16" "usa gh""p_$k36" "pass""word=Inventada123" \
    "La contrase""ña es inventada123" "escribe a persona""@""example.com" \
    "el servidor es 10.""1.2.3" "llama al 600 ""123 456" "su DNI es 1234""5678Z" \
    "IBAN ES91""21000418450200051332" "mira /ho""me/alguien/notas" "$(printf 'x %.0s' $(seq 1 141))"; do
    propose "$t"
    [ "$status" -ne 0 ]
    [[ "$output" == *"No lo propongo"* ]]
  done
  run grep -rE "$k16|$k36|nventada123|example|alguien|[0-9]{8}" "$STATE/estado.json"
  [ "$status" -ne 0 ]
}

@test "boundary: 280 caracteres se proponen y 281 no" {
  propose "$(printf 'ab %.0s' $(seq 1 93))x"
  [ "$status" -eq 0 ]
  propose "$(printf 'ab %.0s' $(seq 1 93))xy"
  [ "$status" -ne 0 ]
}

@test "empty negativo: texto u origen vacíos o con comillas angulares en el origen no se proponen" {
  local t
  for t in "" "   "; do
    propose "$t"
    [ "$status" -ne 0 ]
  done
  run python3 "$ADAPTER" propose --texto "$TEXTO" --origen ""
  [ "$status" -ne 0 ]
  propose "$TEXTO" "lo «decidido»"
  [ "$status" -ne 0 ]
  [ "$(vigentes)" -eq 0 ]
}

@test "AC-15 negativo: tras no guardar no se vuelve a proponer y el texto no queda en disco" {
  ciclo s1 u1 "No guardar" "$TEXTO"
  otro_dia
  propose "$TEXTO"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ya dijiste que no"* ]]
  run grep -r "$TEXTO" "$STATE"
  [ "$status" -ne 0 ]
}

@test "AC-12 negativo: una sola tanda al día, también desde otra sesión, y de cuatro como mucho" {
  local i
  for i in 1 2 3 4 5; do propose "Regla inventada $i"; done
  hook ask-pre "$(evento pre s1 u1 - "Regla inventada 1" "Regla inventada 2" "Regla inventada 3" "Regla inventada 4" "Regla inventada 5")"
  [ "$status" -eq 2 ]
  hook ask-pre "$(evento pre s1 u2 - "Regla inventada 1")"
  [ "$status" -eq 0 ]
  hook ask-pre "$(evento pre s2 u3 - "Regla inventada 2")"
  [ "$status" -eq 2 ]
  [[ "$output" == *"hoy"* ]]
  hook stop '{"session_id":"s2","stop_hook_active":false}'
  [ -z "$output" ]
}

@test "una tanda de cuatro guarda solo los que dicen Guardar" {
  local i
  for i in 1 2 3 4; do propose "Regla inventada $i"; done
  local t=("Regla inventada 1" "Regla inventada 2" "Regla inventada 3" "Regla inventada 4")
  hook ask-pre "$(evento pre s1 u1 - "${t[@]}")"
  hook ask-post "$(evento post s1 u1 "Guardar,No guardar,Ahora no,Guardar" "${t[@]}")"
  [ "$(vigentes)" -eq 2 ]
}

@test "stop: recuerda el pendiente con el objeto exacto, una vez por turno" {
  hook stop '{"session_id":"s1","stop_hook_active":false}'
  [ -z "$output" ]
  propose "$TEXTO"
  hook stop '{"session_id":"s1","stop_hook_active":false}'
  [[ "$output" == *'"block"'* ]]
  [[ "$output" == *"$TEXTO"* ]]
  [[ "$output" == *"AskUserQuestion"* ]]
  hook stop '{"session_id":"s1","stop_hook_active":true}'
  [ -z "$output" ]
}

@test "turno que arranca solo (aviso o mensaje de otra sesión): ni aviso ni pregunta" {
  propose "$TEXTO"
  local m
  for m in "<task-notification><status>completed</status></task-notification>" \
    '<cross-session-message from="x">hola</cross-session-message>'; do
    mensaje s1 "$m"
    [ -z "$output" ]
    hook stop '{"session_id":"s1","stop_hook_active":false}'
    [ -z "$output" ]
    hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
    [ "$status" -eq 2 ]
  done
  mensaje s1 "sigue"
  hook ask-pre "$(evento pre s1 u2 - "$TEXTO")"
  [ "$status" -eq 0 ]
}

@test "recuerda que no está construido: no deja pendiente ni escribe" {
  mensaje s1 "recuerda que las actas se cierran el mismo día"
  [[ "$output" != *'"block"'* ]]
  run grep -r "actas" "$STATE"
  [ "$status" -ne 0 ]
  [ "$(vigentes)" -eq 0 ]
}

@test "qué recuerdas: solo la frase entera, con o sin tildes y signos" {
  local m
  for m in "¿qué recuerdas?" "Que recuerdas" "  ¿QUÉ RECUERDAS?  "; do
    mensaje s1 "$m"
    [[ "$output" == *"No tengo ningún recuerdo guardado."* ]]
  done
  mensaje s1 "¿qué recuerdas de la reunión?"
  [[ "$output" != *'"block"'* ]]
}

@test "AC-17 negativo: la lista es solo la lista, sin sugerir olvidar" {
  ciclo s1 u1 Guardar "$TEXTO"
  lista
  local motivo
  motivo="$(printf %s "$output" | python3 -c 'import json,sys;print(json.load(sys.stdin)["reason"])')"
  [ "$motivo" = "Recuerdo esto:
1. «$TEXTO».
   Lo aprobaste el 24 de diciembre." ]
}

@test "AC-25 negativo: un texto ya vigente no se duplica y se dice su número" {
  ciclo s1 u1 Guardar "$TEXTO"
  otro_dia
  propose "$TEXTO"
  [[ "$output" == *"Ya lo recuerdo: es el recuerdo 1."* ]]
  # Pendiente anterior a un guardado hecho por otra vía: se mira otra vez al escribir.
  rm -f "$DB"
  propose "Otra regla"
  hook ask-pre "$(evento pre s2 u2 - "Otra regla")"
  printf '{"idempotency_key":"k","source_ref":"r","observed_at":"2026-12-24T10:00:00Z","text":"Otra regla"}' |
    "$FAKE_NODE" "$BATS_TEST_TMPDIR/bin/cli.ts" observe x "$DB" >/dev/null
  hook ask-post "$(evento post s2 u2 Guardar "Otra regla")"
  [[ "$output" == *"Ya lo recuerdo"* ]]
  [ "$(vigentes)" -eq 1 ]
}

@test "AC-26 negativo: olvidado y aprobado otra vez queda un registro vigente nuevo" {
  ciclo s1 u1 Guardar "$TEXTO"
  local id
  id="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["records"][0]["id"])' "$DB")"
  printf '{"record_id":"%s"}' "$id" | "$FAKE_NODE" "$BATS_TEST_TMPDIR/bin/cli.ts" revoke x "$DB" >/dev/null
  otro_dia
  ciclo s2 u2 Guardar "$TEXTO"
  [[ "$output" == *"Guardado. Es el recuerdo 2."* ]]
  [ "$(vigentes)" -eq 1 ]
  lista
  [[ "$output" == *"2. «$TEXTO»."* ]]
  [[ "$output" != *"1. «"* ]]
}

@test "AC-27 negativo: observe con error no dice Guardado y el texto sigue pendiente" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  modo observe-error
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [[ "$output" == *"No se ha guardado: no puedo escribir en tu memoria."* ]]
  [[ "$output" != *"Guardado."* ]]
  grep -q "$TEXTO" "$STATE/estado.json"
  modo ""
  lista
  [[ "$output" == *"No tengo ningún recuerdo"* ]]
}

@test "AC-27 negativo: recibo sin registro vigente no dice Guardado" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  modo observe-fantasma
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [[ "$output" == *"No puedo confirmar que se haya guardado."* ]]
  [[ "$output" != *"Guardado."* ]]
}

@test "AC-27: respuesta perdida con el registro vigente no dice que no se ha guardado" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  modo observe-perdida
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [[ "$output" == *"Guardado. Es el recuerdo 1."* ]]
  [[ "$output" != *"No se ha guardado"* ]]
  [ "$(vigentes)" -eq 1 ]
}

@test "AC-6 timeout negativo: Cortex roto, ausente, colgado o con basura se dice y no tarda" {
  local m
  for m in export-error export-basura export-cuelga; do
    modo "$m"
    SECONDS=0
    lista
    [ "$SECONDS" -le 3 ]
    [[ "$output" == *"ahora no hay memoria verificada"* ]]
  done
  modo ""
  rm "$BATS_TEST_TMPDIR/bin/cli.ts"
  lista
  [[ "$output" == *"ahora no hay memoria verificada"* ]]
  [[ "$output" == *"falta Cortex"* ]]
  propose "$TEXTO"
  [ "$status" -ne 0 ]
  [[ "$output" == *"falta Cortex"* ]]
}

@test "Node anterior a 22.16: se pide el necesario y no se guarda" {
  fake_node v22.14.0
  propose "$TEXTO"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Node 22.16"* ]]
  lista
  [[ "$output" == *"ahora no hay memoria verificada"* ]]
  [ ! -e "$DB" ]
}

@test "AC-14 negativo: apagado, sin fichero, ilegible o versión no comprobada no hace nada" {
  local caso
  for caso in apagado ilegible version ausente; do
    case "$caso" in
      apagado) config false ;;
      ilegible) echo '{roto' >"$STATE/config.json" ;;
      version) config true; export CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9 ;;
      ausente) rm -f "$STATE/config.json" ;;
    esac
    lista
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
    [ -z "$output" ]
    hook stop '{"session_id":"s1","stop_hook_active":false}'
    [ -z "$output" ]
    [ ! -e "$STATE/estado.json" ]
    [ ! -e "$STATE/eventos.jsonl" ]
  done
}

@test "interruptor: apagado de fábrica, on, off y la frase apaga la memoria" {
  rm -f "$STATE/config.json"
  run python3 "$ADAPTER" status
  [[ "$output" == *"apagada"* ]]
  run python3 "$ADAPTER" on
  [ "$status" -eq 0 ]
  run python3 "$ADAPTER" status
  [[ "$output" == *"encendida"* ]]
  mensaje s1 "apaga la memoria"
  [[ "$output" == *"Memoria apagada"* ]]
  run python3 "$ADAPTER" status
  [[ "$output" == *"apagada"* ]]
  lista
  [ -z "$output" ]
}

@test "primer mensaje de la sesión: explica cómo proponer, una sola vez" {
  mensaje s1 "hola"
  [[ "$output" == *"cortex-memory.py propose"* ]]
  mensaje s1 "sigue"
  [ -z "$output" ]
  CLAUDE_CODE_ENTRYPOINT=sdk-cli mensaje s2 "hola"
  [ -z "$output" ]
}

@test "registro de eventos: anota lo que llega al hook sin guardar textos" {
  ciclo s1 u1 Guardar "$TEXTO"
  grep -q '"hook": "ask-post"' "$STATE/eventos.jsonl"
  grep -q '"entrada": "cli"' "$STATE/eventos.jsonl"
  grep -q '"respuestas": \["Guardar"\]' "$STATE/eventos.jsonl"
  run grep -E "$TEXTO|\"s1\"" "$STATE/eventos.jsonl"
  [ "$status" -ne 0 ]
  [ "$(stat -c %a "$STATE/estado.json")" = "600" ]
}

@test "los payloads de la sonda pasan por el adaptador tal cual" {
  local pre post
  pre="$(python3 -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1]))["pre"]))' "$REPO_ROOT/tests/fixtures/se576-sonda/payloads.json")"
  post="$(python3 -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1]))["post_guardar"]))' "$REPO_ROOT/tests/fixtures/se576-sonda/payloads.json")"
  propose "$TEXTO"
  hook ask-pre "$pre"
  [ "$status" -eq 0 ]
  hook ask-post "$post"
  [[ "$output" == *"Guardado. Es el recuerdo 1."* ]]
}

@test "los hooks salen 0 con entrada vacía o rota y no escriben" {
  local h
  for h in prompt ask-pre ask-post stop; do
    hook "$h" ""
    [ "$status" -eq 0 ]
    hook "$h" "{roto"
    [ "$status" -eq 0 ]
  done
  [ "$(vigentes)" -eq 0 ]
}
