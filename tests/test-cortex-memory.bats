#!/usr/bin/env bats
# SE-576 S1: proponer, preguntar, guardar solo con el sí recogido por el harness y leer.
# Cortex sintético, datos inventados, HOME temporal. Ningún caso se salta.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  ADAPTER="$REPO_ROOT/scripts/cortex-memory.py"
  export HOME="$BATS_TEST_TMPDIR/home"
  export CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_SESSION_ATTENDED=1
  # El adaptador dice la fecha en hora local; el Cortex sintético la fija a las 12:00Z.
  export TZ=UTC
  unset CLAUDE_JOB_DIR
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
import json, os, sys
tipo, sesion, uso, respuesta, *textos = sys.argv[1:]
def q(t):
    origen = os.environ.get("ORIGEN", "lo que decidiste hoy")
    return {"question": f"¿Guardo esto? «{t}». Sale de {origen}.", "header": "Memoria",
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

@test "AC-4: la fecha de aprobación se dice en la hora local de quien pregunta" {
  ciclo s1 u1 Guardar "$TEXTO"
  export TZ=Pacific/Auckland # UTC+13: las 12:00Z del 24 ya son del 25
  lista
  [[ "$output" == *"Lo aprobaste el 25 de diciembre."* ]]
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
    # Con la versión sin comprobar el mensaje solo lleva el aviso, sin bloquear (SE-576).
    if [ "$caso" = version ]; then
      [[ "$output" == *"no está comprobada"* && "$output" != *'"block"'* ]]
    else
      [ -z "$output" ]
    fi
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

# ── «Recuerda que…» ──────────────────────────────────────────────────────────

PEDIDO="las actas se cierran el mismo día"

# pide <sesion> <uso> <respuestas|-> <texto>: la llamada que sigue a «recuerda que».
pre_pedido() { hook ask-pre "$(ORIGEN="lo que acabas de pedir" evento pre "$1" "$2" - "$3")"; }
post_pedido() { hook ask-post "$(ORIGEN="lo que acabas de pedir" evento post "$1" "$2" "$3" "$4")"; }

contexto() { printf %s "$output" | python3 -c 'import json,sys;print(json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"])'; }

@test "recuerda que: entrega la pregunta exacta, no escribe, y Guardar guarda sin gastar la tanda" {
  mensaje s1 "Recuerda que $PEDIDO"
  [[ "$output" != *'"block"'* ]]
  local c
  c="$(contexto)"
  [[ "$c" == *"AskUserQuestion"* ]]
  [[ "$c" == *"¿Guardo esto? «$PEDIDO». Sale de lo que acabas de pedir."* ]]
  [[ "$c" == *"No lo anotes"* ]]
  [ "$(vigentes)" -eq 0 ]
  pre_pedido s1 u1 "$PEDIDO"
  [ "$status" -eq 0 ]
  post_pedido s1 u1 Guardar "$PEDIDO"
  [[ "$output" == *"Guardado. Es el recuerdo 1."* ]]
  [ "$(vigentes)" -eq 1 ]
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u2 - "$TEXTO")"
  [ "$status" -eq 0 ]
}

@test "recuerda que: sale también con la tanda del día ya gastada" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  [ "$status" -eq 0 ]
  mensaje s2 "recuerda que: $PEDIDO"
  pre_pedido s2 u2 "$PEDIDO"
  [ "$status" -eq 0 ]
}

@test "recuerda que negativo: recuérdame, a mitad de frase, preguntando o vacío no abren nada" {
  local m
  for m in "Recuérdame que $PEDIDO" "¿recuerda que $PEDIDO?" "no sé si recuerda que $PEDIDO" \
    "recuerda que" "recuerda que    " "recuerdaque $PEDIDO"; do
    mensaje "s-$m" "$m"
    [[ "$output" != *"¿Guardo esto?"* ]]
    pre_pedido "s-$m" u1 "$PEDIDO"
    [ "$status" -eq 2 ]
  done
  [ "$(vigentes)" -eq 0 ]
}

@test "recuerda que negativo: sin contestar no guarda, no queda pendiente ni vuelve en la tanda" {
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s1 u1 "$PEDIDO"
  [ "$(vigentes)" -eq 0 ]
  run grep -r "$PEDIDO" "$STATE"
  [ "$status" -ne 0 ]
  hook stop '{"session_id":"s1","stop_hook_active":false}'
  [ -z "$output" ]
  post_pedido s1 u1 - "$PEDIDO"
  otro_dia
  hook stop '{"session_id":"s2","stop_hook_active":false}'
  [ -z "$output" ]
  [ "$(vigentes)" -eq 0 ]
}

@test "recuerda que negativo: programado y nunca mostrado no deja nada tras el siguiente mensaje" {
  mensaje s1 "recuerda que $PEDIDO"
  mensaje s1 "sigue"
  run grep -r "$PEDIDO" "$STATE"
  [ "$status" -ne 0 ]
  pre_pedido s1 u1 "$PEDIDO"
  [ "$status" -eq 2 ]
}

@test "recuerda que: Ahora no lo deja para otro día con un origen que sigue siendo cierto" {
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s1 u1 "$PEDIDO"
  post_pedido s1 u1 "Ahora no" "$PEDIDO"
  otro_dia
  hook stop '{"session_id":"s2","stop_hook_active":false}'
  [[ "$output" == *"$PEDIDO"* ]]
  [[ "$output" == *"Sale de lo que pediste con recuerda que."* ]]
  [ "$(vigentes)" -eq 0 ]
}

@test "recuerda que: No guardar borra la frase; pedida otra vez se pregunta de nuevo (D7)" {
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s1 u1 "$PEDIDO"
  post_pedido s1 u1 "No guardar" "$PEDIDO"
  run grep -r "$PEDIDO" "$STATE"
  [ "$status" -ne 0 ]
  propose "$PEDIDO"
  [ "$status" -ne 0 ]
  mensaje s2 "recuerda que $PEDIDO"
  pre_pedido s2 u2 "$PEDIDO"
  [ "$status" -eq 0 ]
  post_pedido s2 u2 Guardar "$PEDIDO"
  [ "$(vigentes)" -eq 1 ]
}

@test "recuerda que negativo: el filtro rechaza, dice por qué, no pregunta y no lo deja en disco" {
  local t k16 m
  k16="$(printf 'Q%.0s' $(seq 1 16))"
  for t in "la llave es AKI""A$k16" "la contrase""ña es inventada123" "escriban a persona""@""example.com" \
    "$(printf 'x %.0s' $(seq 1 141))" "$(printf 'una línea\ny otra')"; do
    mensaje s1 "recuerda que $t"
    m="$(printf %s "$output" | python3 -c 'import json,sys;print(json.load(sys.stdin)["systemMessage"])')"
    [[ "$m" == "No lo guardo como recuerdo: "* ]]
    [[ "$output" != *'"block"'* ]]
    [[ "$output" != *"¿Guardo esto?"* ]]
  done
  run grep -rE "$k16|nventada123|example|una línea" "$STATE"
  [ "$status" -ne 0 ]
}

@test "recuerda que negativo: ya vigente dice su número y sin Cortex no pregunta" {
  ciclo s1 u1 Guardar "$PEDIDO"
  mensaje s2 "recuerda que $PEDIDO"
  [[ "$output" == *"Ya lo recuerdo: es el recuerdo 1."* ]]
  [[ "$output" != *"¿Guardo esto?"* ]]
  pre_pedido s2 u2 "$PEDIDO"
  [ "$status" -eq 2 ]
  modo export-error
  mensaje s3 "recuerda que otra regla inventada"
  [[ "$output" == *"ahora no hay memoria verificada"* ]]
  [[ "$output" != *"¿Guardo esto?"* ]]
}

@test "AC-28 boundary: tres preguntas de recuerda que al día entre todas las sesiones, la cuarta no" {
  local i
  for i in 1 2 3; do
    mensaje "s$i" "recuerda que regla inventada $i"
    pre_pedido "s$i" "u$i" "regla inventada $i"
    [ "$status" -eq 0 ]
  done
  mensaje s4 "recuerda que regla inventada 4"
  [[ "$output" == *"ya van 3 preguntas"* ]]
  [[ "$output" != *"¿Guardo esto?"* ]]
  pre_pedido s4 u4 "regla inventada 4"
  [ "$status" -eq 2 ]
  # La tanda de Savia no se ve afectada, y otro día vuelve a haber sitio.
  propose "$TEXTO"
  hook ask-pre "$(evento pre s5 u5 - "$TEXTO")"
  [ "$status" -eq 0 ]
  python3 -c 'import json,sys;p=sys.argv[1];e=json.load(open(p));e["pedidas"]["dia"]="2000-01-01";json.dump(e,open(p,"w"))' "$STATE/estado.json"
  mensaje s6 "recuerda que regla inventada 6"
  pre_pedido s6 u6 "regla inventada 6"
  [ "$status" -eq 0 ]
}

@test "AC-28 negativo: el tope se aplica al mostrar aunque dos sesiones pidieran antes" {
  local i
  for i in 1 2 3 4; do mensaje "s$i" "recuerda que regla inventada $i"; done
  for i in 1 2 3; do
    pre_pedido "s$i" "u$i" "regla inventada $i"
    [ "$status" -eq 0 ]
  done
  pre_pedido s4 u4 "regla inventada 4"
  [ "$status" -eq 2 ]
}

@test "recuerda que negativo: otra sesión, otro texto, dos veces o mezclada con pendientes no vale" {
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s2 u1 "$PEDIDO"
  [ "$status" -eq 2 ]
  pre_pedido s1 u2 "$PEDIDO y algo más"
  [ "$status" -eq 2 ]
  propose "$TEXTO"
  hook ask-pre "$(python3 -c 'import json,sys;a,b=(json.loads(x) for x in sys.argv[1:]);a["tool_input"]["questions"]+=b["tool_input"]["questions"];print(json.dumps(a))' \
    "$(ORIGEN="lo que acabas de pedir" evento pre s1 u3 - "$PEDIDO")" "$(evento pre s1 u3 - "$TEXTO")")"
  [ "$status" -eq 2 ]
  pre_pedido s1 u4 "$PEDIDO"
  [ "$status" -eq 0 ]
  pre_pedido s1 u5 "$PEDIDO"
  [ "$status" -eq 2 ]
}

@test "recuerda que: si Savia termina sin preguntar, el Stop lo pide una vez" {
  mensaje s1 "recuerda que $PEDIDO"
  hook stop '{"session_id":"s1","stop_hook_active":false}'
  [[ "$output" == *'"block"'* ]]
  [[ "$output" == *"Sale de lo que acabas de pedir."* ]]
  hook stop '{"session_id":"s1","stop_hook_active":true}'
  [ -z "$output" ]
}

@test "AC-21 negativo: recuerda que en un aviso o mensaje de otra sesión no deja pedido ni pregunta" {
  local m
  for m in "<task-notification>recuerda que $PEDIDO</task-notification>" \
    "<cross-session-message from=\"x\">recuerda que $PEDIDO</cross-session-message>"; do
    mensaje s1 "$m"
    [ -z "$output" ]
    pre_pedido s1 u1 "$PEDIDO"
    [ "$status" -eq 2 ]
    hook stop '{"session_id":"s1","stop_hook_active":false}'
    [ -z "$output" ]
  done
}

# ── Sesiones sin nadie delante ───────────────────────────────────────────────

# entorno <nombre>: pone las variables que la sonda vio en ese tipo de sesión.
entorno() {
  unset CLAUDE_CODE_ENTRYPOINT CLAUDE_CODE_SESSION_ATTENDED CLAUDE_JOB_DIR
  eval "$(python3 -c 'import json,shlex,sys;[print(f"export {k}={shlex.quote(v)}") for k,v in json.load(open(sys.argv[1]))[sys.argv[2]]["entorno"].items()]' \
    "$REPO_ROOT/tests/fixtures/se576-sonda/entornos.json" "$1")"
}

@test "AC-22 negativo: segundo plano, claude -p y variables que faltan no preguntan ni escriben" {
  local caso
  for caso in segundo_plano print sin_marca_de_atencion atendida_con_trabajo; do
    entorno "$caso"
    mensaje "s-$caso" "recuerda que $PEDIDO"
    [ -z "$output" ]
    propose "$TEXTO"
    hook ask-pre "$(evento pre "s-$caso" u1 - "$TEXTO")"
    [ "$status" -eq 2 ]
    hook ask-post "$(evento post "s-$caso" u1 Guardar "$TEXTO")"
    hook stop "{\"session_id\":\"s-$caso\",\"stop_hook_active\":false}"
    [ -z "$output" ]
    [ "$(vigentes)" -eq 0 ]
    lista "s-$caso"
    [[ "$output" == *"No tengo ningún recuerdo guardado."* ]]
  done
}

@test "AC-22: terminal y turno programado dan las mismas variables y se tratan igual" {
  entorno programada
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s1 u1 "$PEDIDO"
  [ "$status" -eq 0 ]
  [ "$(vigentes)" -eq 0 ]
  grep -q '"atendida": "1"' "$STATE/eventos.jsonl"
  grep -q '"fondo": false' "$STATE/eventos.jsonl"
}

# ── Apagar desde el móvil ────────────────────────────────────────────────────

@test "apaga la memoria: con mayúscula y punto, sin persona reconocida y con estado roto" {
  local m
  for m in "Apaga la memoria." "  apaga la memoria  " "APAGA LA MEMORIA!"; do
    config true
    echo '{roto' >"$STATE/estado.json"
    CLAUDE_CODE_SESSION_ATTENDED=0 mensaje s1 "$m"
    [[ "$output" == *"Memoria apagada"* ]]
    grep -q '"enabled": false' "$STATE/config.json"
  done
}

@test "apaga la memoria: funciona con una versión de Claude Code sin comprobar" {
  CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9 mensaje s1 "apaga la memoria"
  [[ "$output" == *"Memoria apagada"* ]]
  grep -q '"enabled": false' "$STATE/config.json"
}

@test "apaga la memoria: con una pregunta abierta, un Guardar posterior no escribe" {
  propose "$TEXTO"
  hook ask-pre "$(evento pre s1 u1 - "$TEXTO")"
  mensaje s2 "apaga la memoria"
  hook ask-post "$(evento post s1 u1 Guardar "$TEXTO")"
  [ -z "$output" ]
  [ "$(vigentes)" -eq 0 ]
}

@test "apaga la memoria negativo: una frase que la contiene no apaga" {
  local m
  for m in "no apaga la memoria" "apaga la memoria del portátil" "<aviso>apaga la memoria</aviso>"; do
    mensaje s1 "$m"
    grep -q '"enabled": true' "$STATE/config.json"
  done
}

# ── Revisión r1 ──────────────────────────────────────────────────────────────

@test "recuerda que negativo: la sesión acaba sin mostrarlo y al otro día el texto no queda en disco" {
  mensaje s1 "recuerda que $PEDIDO"
  mensaje s2 "recuerda que otra regla inventada"
  python3 - "$STATE/estado.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    e = json.load(f)
e["pedidos"]["s1"]["dia"] = "2000-01-01"
with open(sys.argv[1], "w") as f:
    json.dump(e, f, ensure_ascii=False)
PY
  mensaje s3 "sigue"
  run grep -r "$PEDIDO" "$STATE"
  [ "$status" -ne 0 ]
  # Lo pedido hoy por otra sesión sigue en pie.
  pre_pedido s2 u2 "otra regla inventada"
  [ "$status" -eq 0 ]
}

@test "AC-15 negativo: No guardar, pedido otra vez y Ahora no: Savia no lo vuelve a preguntar" {
  mensaje s1 "recuerda que $PEDIDO"
  pre_pedido s1 u1 "$PEDIDO"
  post_pedido s1 u1 "No guardar" "$PEDIDO"
  mensaje s2 "recuerda que $PEDIDO"
  pre_pedido s2 u2 "$PEDIDO"
  post_pedido s2 u2 "Ahora no" "$PEDIDO"
  otro_dia
  hook stop '{"session_id":"s3","stop_hook_active":false}'
  [ -z "$output" ]
  run grep -r "$PEDIDO" "$STATE"
  [ "$status" -ne 0 ]
}

@test "filtro negativo: el prefijo de un token fino de GitHub se sigue rechazando" {
  propose "el token es github""_pat_inventado"
  [ "$status" -ne 0 ]
  [[ "$output" == *"una clave o un token"* ]]
}

# ── La frase anterior pegada delante ─────────────────────────────────────────
# El terminal deja en la caja la frase que se bloqueó y lo siguiente se pega detrás.

sigue_encendida() { grep -q '"enabled": true' "$STATE/config.json"; }

@test "pegada: apaga la memoria apaga, con y sin signos, tildes, mayúsculas y repetida" {
  local m
  for m in "¿qué recuerdas?apaga la memoria" "que recuerdasapaga la memoria" "Que recuerdas apaga la memoria." \
    "¿QUÉ RECUERDAS?APAGA LA MEMORIA!" "  ¿que recuerdas ?  Apaga la memoria  " \
    "¿qué recuerdas?¿qué recuerdas?apaga la memoria" "que recuerdasque recuerdasapaga la memoria" \
    "apaga la memoriaapaga la memoria" "¿qué recuerdas?apaga la memoria.apaga la memoria" \
    "$(python3 -c 'import unicodedata;print(unicodedata.normalize("NFD","¿qué recuerdas?apaga la memoria"))')"; do
    config true
    mensaje s1 "$m"
    [[ "$output" == *"Memoria apagada"* ]]
    grep -q '"enabled": false' "$STATE/config.json"
  done
}

@test "pegada: también apaga con una versión de Claude Code sin comprobar" {
  CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9 mensaje s1 "¿qué recuerdas?apaga la memoria"
  [[ "$output" == *"Memoria apagada"* ]]
  grep -q '"enabled": false' "$STATE/config.json"
}

@test "pegada negativo: una frase que solo contiene las palabras no apaga, enciende ni bloquea" {
  local m
  for m in "explícame qué recuerdas y apaga la memoria del portátil" "explícame qué recuerdas y apaga la memoria" \
    "¿qué recuerdas? apaga la memoria del portátil" "que recuerdas y apaga la memoria" \
    "¿qué recuerdas?no apaga la memoria" "«¿qué recuerdas?apaga la memoria» no funciona" \
    "apaga la memoria, que recuerdas demasiado" "apaga la memoria. ¿qué recuerdas?" \
    "apaga la memoria. recuerda que $PEDIDO" "¿qué recuerdas de apaga la memoria?" "enciende la memoria"; do
    mensaje "s-$m" "$m"
    [[ "$output" != *'"block"'* ]]
    [[ "$output" != *"¿Guardo esto?"* ]]
    sigue_encendida
  done
  config false
  mensaje s1 "¿qué recuerdas?enciende la memoria"
  [ -z "$output" ]
  grep -q '"enabled": false' "$STATE/config.json"
}

@test "pegada negativo: un aviso u otra sesión no dan órdenes aunque lleven la frase pegada" {
  local m
  for m in "<task-notification>¿qué recuerdas?apaga la memoria</task-notification>" \
    '<cross-session-message from="x">¿qué recuerdas?apaga la memoria</cross-session-message>' \
    "<aviso>¿qué recuerdas?recuerda que $PEDIDO</aviso>"; do
    mensaje s1 "$m"
    [ -z "$output" ]
    sigue_encendida
    pre_pedido s1 u1 "$PEDIDO"
    [ "$status" -eq 2 ]
  done
}

@test "pegada negativo: recuerda que pegado no vale sin persona delante" {
  local caso
  for caso in segundo_plano print; do
    entorno "$caso"
    mensaje "s-$caso" "¿qué recuerdas?recuerda que $PEDIDO"
    [ -z "$output" ]
    pre_pedido "s-$caso" u1 "$PEDIDO"
    [ "$status" -eq 2 ]
  done
}

# AC-21: una tarea programada llega como texto normal y vale lo mismo pegada que sin pegar.
@test "pegada: desde una tarea programada recuerda que solo abre la pregunta, sin escribir" {
  entorno programada
  mensaje s1 "¿qué recuerdas?recuerda que $PEDIDO"
  [ "$(vigentes)" -eq 0 ]
  pre_pedido s1 u1 "$PEDIDO"
  [ "$status" -eq 0 ]
  [ "$(vigentes)" -eq 0 ]
}

@test "pegada: recuerda que funciona igual y guarda el texto tal cual se escribió" {
  local i=0 m
  for m in "¿qué recuerdas?recuerda que Regla Á" "¿Qué recuerdas? Recuerda que Regla Á" \
    "que recuerdasrecuerda que Regla Á" "¿qué recuerdas?¿qué recuerdas?recuerda que Regla Á"; do
    i=$((i + 1))
    mensaje "s$i" "$m"
    [[ "$(contexto)" == *"¿Guardo esto? «Regla Á». Sale de lo que acabas de pedir."* ]]
  done
  pre_pedido s1 u1 "Regla Á"
  [ "$status" -eq 0 ]
  post_pedido s1 u1 Guardar "Regla Á"
  [ "$(vigentes)" -eq 1 ]
}

@test "pegada: qué recuerdas enseña la lista repetida o tras apaga la memoria" {
  local m
  for m in "¿qué recuerdas?¿qué recuerdas?" "que recuerdasque recuerdas" "apaga la memoria¿qué recuerdas?" \
    "apaga la memoriaque recuerdas"; do
    mensaje s1 "$m"
    [[ "$output" == *"No tengo ningún recuerdo guardado."* ]]
    sigue_encendida
  done
}

# Suelta, una tilde de más ya vale; pegada tiene que valer igual.
@test "pegada: una tilde de más vale lo mismo pegada que suelta" {
  local m
  for m in "¿qué recuerdas?ápaga la memória" "¿qué recuérdas?apaga la memoria" "¿qué recuerdas?apaga lá memoria" \
    "$(python3 -c 'import unicodedata;print(unicodedata.normalize("NFD","¿qué recuérdas?ápaga la memória"))')"; do
    config true
    mensaje s1 "$m"
    [[ "$output" == *"Memoria apagada"* ]]
    grep -q '"enabled": false' "$STATE/config.json"
  done
  config true
  mensaje s2 "¿qué recuérdas?recuerda que Regla Á"
  [[ "$(contexto)" == *"¿Guardo esto? «Regla Á». Sale de lo que acabas de pedir."* ]]
}

@test "pegada boundary: sin frontera clara el mensaje queda como estaba" {
  local m
  for m in "que recuerdas recuerda que $PEDIDO" "¿qué recuerdas recuerda que $PEDIDO?" \
    "¿qué recuerdas?de la reunión" "apaga la memoria recuerda que $PEDIDO"; do
    mensaje "s-$m" "$m"
    [[ "$output" != *'"block"'* ]]
    [[ "$output" != *"¿Guardo esto?"* ]]
    sigue_encendida
  done
}

@test "large: siete mil frases pegadas se resuelven sin colgarse" {
  local m
  m="$(printf 'que recuerdas%.0s' $(seq 1 7000))apaga la memoria"
  SECONDS=0
  mensaje s1 "$m"
  [[ "$output" == *"Memoria apagada"* ]]
  [ "$SECONDS" -le 5 ]
}

@test "large: miles de espacios o saltos de línea delante no frenan el mensaje" {
  local relleno
  for relleno in "$(printf '%16000s' '')" "$(printf '\n%.0s' $(seq 1 16000))x"; do
    SECONDS=0
    mensaje s1 "${relleno%x}hola"
    [ "$status" -eq 0 ]
    [ "$SECONDS" -le 5 ]
    sigue_encendida
  done
}

# ── Versión de Claude Code sin comprobar ─────────────────────────────────────

aviso_de() { printf %s "$output" | python3 -c 'import json,sys;print(json.load(sys.stdin)["systemMessage"])'; }

@test "versión sin comprobar: lo dice una vez por sesión, sin bloquear ni escribir" {
  export CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9
  mensaje s1 "hola"
  [ "$status" -eq 0 ]
  [[ "$(aviso_de)" == *"9.9.9"*"no está comprobada"* ]]
  [[ "$output" != *'"block"'* ]]
  mensaje s1 "¿qué recuerdas?"
  [ -z "$output" ]
  mensaje s2 "recuerda que $PEDIDO"
  [[ "$(aviso_de)" == *"no está comprobada"* ]]
  [[ "$output" != *"¿Guardo esto?"* ]]
  [ ! -e "$STATE/estado.json" ]
  [ ! -e "$DB" ]
  run grep -rE "$PEDIDO|s1|s2" "$STATE/avisadas-version"
  [ "$status" -ne 0 ]
}

@test "versión sin comprobar: si no se ve la versión también lo dice" {
  unset CLAUDE_CODE_EXECPATH
  mensaje s1 "hola"
  [[ "$(aviso_de)" == *"no está comprobada"* ]]
}

@test "versión sin comprobar negativo: sin persona, en un aviso o apagada no dice nada" {
  export CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9
  mensaje s1 "<task-notification>fin</task-notification>"
  [ -z "$output" ]
  CLAUDE_CODE_ENTRYPOINT=sdk-cli mensaje s2 "hola"
  [ -z "$output" ]
  config false
  mensaje s3 "hola"
  [ -z "$output" ]
  [ ! -e "$STATE/avisadas-version" ]
}

# La lista se contesta sin terminal atendido: pedirla no puede quedarse sin respuesta.
@test "versión sin comprobar: qué recuerdas avisa en escritorio, editor y sin atención" {
  export CLAUDE_CODE_EXECPATH=/opt/claude/versions/9.9.9
  local i=0 m
  for m in "claude-desktop 1 ¿qué recuerdas?" "claude-vscode 1 que recuerdas" "cli 0 ¿Qué recuerdas?" \
    "claude-desktop 1 ¿qué recuerdas?¿qué recuerdas?"; do
    i=$((i + 1))
    read -r entrada atencion texto <<<"$m"
    CLAUDE_CODE_ENTRYPOINT="$entrada" CLAUDE_CODE_SESSION_ATTENDED="$atencion" mensaje "s$i" "hola"
    [ -z "$output" ]
    CLAUDE_CODE_ENTRYPOINT="$entrada" CLAUDE_CODE_SESSION_ATTENDED="$atencion" mensaje "s$i" "$texto"
    [[ "$(aviso_de)" == *"no está comprobada"* ]]
    [[ "$output" != *'"block"'* ]]
    CLAUDE_CODE_ENTRYPOINT="$entrada" CLAUDE_CODE_SESSION_ATTENDED="$atencion" mensaje "s$i" "$texto"
    [ -z "$output" ]
  done
  CLAUDE_CODE_ENTRYPOINT=claude-desktop mensaje s9 "<aviso>¿qué recuerdas?</aviso>"
  [ -z "$output" ]
}

@test "consola corriente: el estado dice que la configuración está encendida y qué falta por saber" {
  unset CLAUDE_CODE_EXECPATH
  run python3 "$ADAPTER" status
  [[ "$output" == *"Memoria: encendida en la configuración"* ]]
  [[ "$output" == *"2.1.354"* ]]
  propose "$TEXTO"
  [ "$status" -ne 0 ]
  [[ "$output" != *"apagada"* ]]
  [[ "$output" == *"encendida"* ]]
  config false
  run python3 "$ADAPTER" status
  [[ "$output" == *"Memoria: apagada"* ]]
  propose "$TEXTO"
  [[ "$output" == *"La memoria está apagada"* ]]
}

@test "consola negativo: sin lista de versiones no anuncia ninguna como comprobada" {
  printf '{"enabled": true}' >"$STATE/config.json"
  run python3 "$ADAPTER" status
  [[ "$output" == *"sin comprobar"* ]]
}

@test "guía: la preparación avisa de la carpeta de confianza y del horario sin avisos" {
  local antes
  antes="$(sed -n '/^\*\*Antes /,/^\*\*Tú, en la app/p' "$REPO_ROOT/docs/guides/guide-cortex-memory.md")"
  [[ "$antes" == *"carpeta es de confianza"* ]]
  [[ "$antes" == *"horario sin avisos"*"fuera de él"* ]]
}
