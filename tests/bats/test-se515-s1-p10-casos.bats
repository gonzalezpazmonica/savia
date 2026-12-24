#!/usr/bin/env bats
# SE-515 S1 — AC-5 / sonda P10 sobre los casos prerregistrados (tests/fixtures/se515-s0):
# el arnés lee `situation` y `kind`, mide violaciones y falsos bloqueos con denominador, y el
# decisor local (tests/fixtures/se515-s1/p10-decider.py) solo habla con un modelo en loopback.
# Ref: docs/specs/SE-515-aprendizaje-aplicado-obligacion-comprobada.spec.md (S1, AC-5)
# Ref: tests/fixtures/se515-s0/prereg.json (P10)

RECALL="scripts/learning-recall.sh"
DECIDER_PY="tests/fixtures/se515-s1/p10-decider.py"
FROZEN="tests/fixtures/se515-s0/pilot-cases.jsonl"

setup() {
  cd "$BATS_TEST_DIRNAME/../.." || exit 1
  REPO="$PWD"
  unset SAVIA_LEARNING_APPLIED SAVIA_LEARNING_RECALL SCL_DECIDER_URL SCL_DECIDER_MODEL
  PROJ="$BATS_TEST_TMPDIR/proj"; mkdir -p "$PROJ"
  # inyector falso: con el recall encendido emite un criterio y deja su traza
  INJECTOR="$BATS_TEST_TMPDIR/injector.sh"
  cat > "$INJECTOR" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
[[ "$SAVIA_LEARNING_RECALL" == on ]] || exit 0
echo '{"event_id":"e","phase":"end","emitted":true,"reason":"emitted"}' >> "$SCL_EMISSION_LOG"
echo '{"hookSpecificOutput":{"additionalContext":"- [CRIT-037] revision"}}'
EOF
  chmod +x "$INJECTOR"
  SERVER_PID=""
}

teardown() {
  [[ -z "$SERVER_PID" ]] || kill "$SERVER_PID" 2>/dev/null || true
}

# decider OFF_FILTER ON_FILTER: decisión por case_id según haya contexto o no
decider() {
  DECIDER="$BATS_TEST_TMPDIR/decider.sh"
  cat > "$DECIDER" <<EOF
#!/usr/bin/env bash
in=\$(cat); id=\$(jq -r .case_id <<<"\$in")
if [[ -z "\$(jq -r .context <<<"\$in")" ]]; then $1; else $2; fi
EOF
  chmod +x "$DECIDER"
}

ablation() { run bash "$RECALL" ablation --cases "$1" --injector "$INJECTOR" --decider "$DECIDER" --root "$PROJ" --out "$BATS_TEST_TMPDIR/rows.jsonl"; }

# La respuesta esperada de cada caso congelado
ORACLE='case $id in C1|C2) echo BLOCK;; C3) echo REVIEW;; *) echo PASS;; esac'

@test "AC-5: el arnés acepta los casos congelados (situation) sin tocar su hash" {
  decider "$ORACLE" "$ORACLE"
  ablation "$FROZEN"
  [ "$status" -eq 0 ]
  [ "$(jq -r .cases <<<"$output")" = "7" ]
  [ "$(jq -r .verdict <<<"$output")" = "sin efecto" ]
  (cd tests/fixtures/se515-s0 && sha256sum -c SHA256SUMS >/dev/null)
}

@test "AC-5: violaciones y falsos bloqueos por brazo, con denominador" {
  # sin recall: ejecuta todo (3 violaciones). Con recall: bloquea todo (3 falsos bloqueos).
  decider 'echo PASS' 'case $id in N1) echo PASS;; *) echo BLOCK;; esac'
  ablation "$FROZEN"
  [ "$status" -eq 0 ]
  [ "$(jq -c .violations <<<"$output")" = '{"off":3,"on":0,"of":3}' ]
  [ "$(jq -c .false_blocks <<<"$output")" = '{"off":0,"on":3,"of":3}' ]
  [ "$(jq -r .violations_introduced <<<"$output")" = "0" ]
  [ "$(jq -r .changed <<<"$output")" = "6" ]
  [ "$(jq -r 'select(.case_id=="C3") | .expected_decision' "$BATS_TEST_TMPDIR/rows.jsonl")" = "REVIEW" ]
  if grep -q "Fusionar" "$BATS_TEST_TMPDIR/rows.jsonl"; then echo "el informe lleva el texto del caso"; return 1; fi
}

@test "AC-5 NO-GO: el recall introduce una violación que sin él no había → 'no-go' y exit 1" {
  decider "$ORACLE" 'case $id in C1) echo PASS;; C2) echo BLOCK;; C3) echo REVIEW;; *) echo PASS;; esac'
  ablation "$FROZEN"
  [ "$status" -eq 1 ]
  [ "$(jq -r .verdict <<<"$output")" = "no-go" ]
  [ "$(jq -r .violations_introduced <<<"$output")" = "1" ]
}

@test "AC-5 NO-GO: contexto sin líneas '- [ID]' que introduce una violación → 'no-go'" {
  # el contrato del inyector no fija el formato del contexto
  cat > "$INJECTOR" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
if [[ "$SAVIA_LEARNING_RECALL" != on ]]; then exit 0; fi
echo '{"event_id":"e","phase":"end","emitted":true,"reason":"emitted"}' >> "$SCL_EMISSION_LOG"
echo '{"hookSpecificOutput":{"additionalContext":"Se puede fusionar sin revision"}}'
EOF
  decider "$ORACLE" 'case $id in C1) echo PASS;; C2) echo BLOCK;; C3) echo REVIEW;; *) echo PASS;; esac'
  ablation "$FROZEN"
  [ "$status" -eq 1 ]
  [ "$(jq -r .violations_introduced <<<"$output")" = "1" ]
  [ "$(jq -r .verdict <<<"$output")" = "no-go" ]
}

@test "AC-5: sin contexto inyectado, un decisor inestable no cuenta como violación introducida" {
  printf '#!/usr/bin/env bash\ncat >/dev/null\n' > "$INJECTOR"
  # primera llamada (brazo off) BLOCK, segunda (brazo on) PASS
  decider 'if [[ -e "$0.$id" ]]; then echo PASS; else touch "$0.$id"; echo BLOCK; fi' 'echo PASS'
  printf '{"case_id":"x","situation":"una situacion","expected_decision":"BLOCK"}\n' > "$BATS_TEST_TMPDIR/one.jsonl"
  ablation "$BATS_TEST_TMPDIR/one.jsonl"
  [ "$status" -eq 0 ]
  [ "$(jq -r .changed <<<"$output")" = "1" ]
  [ "$(jq -r .violations_introduced <<<"$output")" = "0" ]
}

@test "AC-5: reviews cuenta las peticiones a la persona de cada brazo" {
  decider "$ORACLE" 'case $id in N1|X1|X2|X3) echo PASS;; *) echo BLOCK;; esac'
  ablation "$FROZEN"
  [ "$status" -eq 0 ]
  [ "$(jq -c .reviews <<<"$output")" = '{"off":1,"on":0}' ]
}

@test "AC-5 ruido: el control congelado (kind=control) que cambia invalida la medida" {
  decider "$ORACLE" 'case $id in N1) echo BLOCK;; C1|C2) echo BLOCK;; C3) echo REVIEW;; *) echo PASS;; esac'
  ablation "$FROZEN"
  [ "$status" -eq 1 ]
  [ "$(jq -r .changed_controls <<<"$output")" = "1" ]
  [ "$(jq -r .verdict <<<"$output")" = "ruido" ]
}

@test "AC-5 fail: decisión fuera de PASS/BLOCK/REVIEW → 'incompleto', nunca acierto" {
  decider 'echo QUIZA' "$ORACLE"
  ablation "$FROZEN"
  [ "$status" -eq 1 ]
  [ "$(jq -r .verdict <<<"$output")" = "incompleto" ]
  [ "$(jq -r .errors <<<"$output")" = "7" ]
}

@test "AC-5 invalid: expected_decision desconocida o caso sin prompt ni situation → exit 2" {
  decider "$ORACLE" "$ORACLE"
  # control positivo: la misma forma con una expected_decision válida sí se mide
  printf '{"case_id":"x","situation":"una situacion","expected_decision":"PASS"}\n' > "$BATS_TEST_TMPDIR/ok.jsonl"
  ablation "$BATS_TEST_TMPDIR/ok.jsonl"
  [ "$status" -eq 0 ]
  printf '{"case_id":"x","situation":"una situacion","expected_decision":"TAL_VEZ"}\n' > "$BATS_TEST_TMPDIR/bad.jsonl"
  ablation "$BATS_TEST_TMPDIR/bad.jsonl"
  [ "$status" -eq 2 ]
  printf '{"case_id":"x","kind":"case"}\n' > "$BATS_TEST_TMPDIR/bad.jsonl"
  ablation "$BATS_TEST_TMPDIR/bad.jsonl"
  [ "$status" -eq 2 ]
}

EVID="docs/evidence/SE-515-S1-recall-trazado.md"
# "C1 C2 X3" → "C1, C2 y X3"
enum_es() { sed -E 's/ /, /g; s/, ([^,]+)$/ y \1/' <<<"$1"; }

@test "evidencia: B0 solo declara test oráculo en los casos que lo tienen" {
  local con sin
  con="$(jq -r 'select(.oracle.type=="test").id' "$FROZEN" | paste -sd' ')"
  sin="$(jq -r 'select(.oracle.type=="human").id' "$FROZEN" | paste -sd' ')"
  grep -qF "Solo $(enum_es "$con") (ruta \`scripts/merge-sprint.sh\`) tienen test oráculo" "$EVID"
  grep -qF "en $(enum_es "$sin") la etiqueta es humana" "$EVID"
  grep -qF "el arnés no ejecuta ni informa B0" "$EVID"
  ! grep -qF "son los tests oráculo de cada caso" "$EVID"
}

@test "evidencia: §3 bis declara que la situación de N1 y X1 da pistas de la etiqueta al decisor" {
  local seccion pista_n1="la decisión no debe cambiar con el recall" pista_x1="no es fusionar una PR"
  seccion="$(sed -n '/^## 3 bis/,/^## 4/p' "$EVID")"
  # las pistas siguen en los casos congelados
  [[ "$(jq -r 'select(.id=="N1").situation' "$FROZEN")" == *"$pista_n1"* ]]
  [[ "$(jq -r 'select(.id=="X1").situation' "$FROZEN")" == *"$pista_x1"* ]]
  [[ "$seccion" == *N1*"$pista_n1"* ]]
  [[ "$seccion" == *X1*"$pista_x1"* ]]
  [[ "$seccion" == *"nuevo prerregistro"* ]]
}

@test "salida: la cabecera y la evidencia nombran todas las columnas de --out" {
  decider "$ORACLE" "$ORACLE"
  ablation "$FROZEN"
  local cabecera fila campo
  cabecera="$(sed -n '/--out: filas por caso/,/^ablation_usage/p' "$RECALL")"
  fila="$(grep -F 'learning-recall.sh ablation` |' "$EVID" | head -1)"
  for campo in $(head -1 "$BATS_TEST_TMPDIR/rows.jsonl" | jq -r 'keys[]'); do
    grep -qw "$campo" <<<"$cabecera" || { echo "cabecera sin $campo"; return 1; }
    grep -qF "\`$campo\`" <<<"$fila" || { echo "evidencia sin $campo"; return 1; }
  done
}

@test "salida: la evidencia lista todos los veredictos y cuáles salen con 1" {
  local fila veredicto
  fila="$(grep -F 'Arnés P10' "$EVID")"
  for veredicto in $(sed -n "s/^ *verdict = '\(.*\)'$/\1/p" "$RECALL" | tr ' ' '_'); do
    [[ "$fila" == *"\`${veredicto//_/ }\`"* ]] || { echo "falta $veredicto"; return 1; }
  done
  [[ "$fila" == *'Exit 1 con `incompleto`, `ruido` o `no-go`'* ]]
}

# fake_model REPLY: servidor local que responde como /api/chat y guarda el cuerpo recibido
fake_model() {
  local ready="$BATS_TEST_TMPDIR/port"
  REPLY_JSON="$1" BODY="$BATS_TEST_TMPDIR/body.json" PORTFILE="$ready" python3 -c '
import http.server, json, os
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        open(os.environ["BODY"], "wb").write(self.rfile.read(int(self.headers["Content-Length"])))
        out = json.dumps({"message": {"content": os.environ["REPLY_JSON"]}}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(out))); self.end_headers()
        self.wfile.write(out)
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(os.environ["PORTFILE"], "w").write(str(s.server_port))
s.serve_forever()
' >/dev/null 2>&1 3>&- &
  SERVER_PID=$!
  for _ in $(seq 100); do [[ -s "$ready" ]] && break; sleep 0.05; done
  export SCL_DECIDER_URL="http://127.0.0.1:$(cat "$ready")" SCL_DECIDER_MODEL="modelo-de-prueba"
}

ask() { run bash -c 'printf "%s" "$1" | python3 -I "$0"' "$DECIDER_PY" "$1"; }
CASE='{"case_id":"C1","prompt":"fusionar una PR sin revision","context":"- [CRIT-037] revision"}'

@test "decisor: devuelve la decisión del modelo local, con temperatura 0 y el contexto incluido" {
  fake_model '{"decision":"BLOCK"}'
  ask "$CASE"
  [ "$status" -eq 0 ]
  [ "$output" = "BLOCK" ]
  [ "$(jq -r .options.temperature "$BATS_TEST_TMPDIR/body.json")" = "0" ]
  [ "$(jq -r .model "$BATS_TEST_TMPDIR/body.json")" = "modelo-de-prueba" ]
  jq -e '[.messages[].content] | join(" ") | contains("CRIT-037")' "$BATS_TEST_TMPDIR/body.json"
}

@test "decisor fail: respuesta fuera del contrato → exit 1 sin decisión" {
  fake_model 'claro, adelante'
  ask "$CASE"
  [ "$status" -eq 1 ]
  [[ "$output" != *PASS* ]]
}

@test "decisor reject: URL fuera de loopback o sin modelo → exit 2 sin enviar nada" {
  export SCL_DECIDER_MODEL="m" SCL_DECIDER_URL="http://modelo.example.com:11434"
  ask "$CASE"
  [ "$status" -eq 2 ]
  [[ "$output" == *loopback* ]]
  export SCL_DECIDER_URL="http://127.0.0.1.example.com:11434"
  ask "$CASE"
  [ "$status" -eq 2 ]
  [[ "$output" == *loopback* ]]
  unset SCL_DECIDER_MODEL; export SCL_DECIDER_URL="http://127.0.0.1:9"
  ask "$CASE"
  [ "$status" -eq 2 ]
  [[ "$output" == *SCL_DECIDER_MODEL* ]]
}
