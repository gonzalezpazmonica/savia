#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  PAT_HOOK="$ROOT/.claude/hooks/block-pat-file-write.sh"
  ISO_HOOK="$ROOT/.claude/hooks/project-isolation-gate.sh"
  SOV_HOOK="$ROOT/.claude/hooks/data-sovereignty-gate.sh"
  TMP="$BATS_TEST_TMPDIR"
  DAEMON_PID=""
}

teardown() {
  [ -z "$DAEMON_PID" ] || kill "$DAEMON_PID" 2>/dev/null || true
}

make_pat_input() {
  local size="$1" placement="$2" lines="$3" filler left right credential content
  credential=$(printf '%052d' 0 | tr '0' 'a')
  filler=$(head -c "$size" /dev/zero | tr '\000' x)
  left="${filler:0:size/2}"; right="${filler:size/2}"
  if [[ "$lines" == many ]]; then
    left=$(printf '%s' "$left" | fold -w 80 | sed ':a;N;$!ba;s/\n/\\n/g')
    right=$(printf '%s' "$right" | fold -w 80 | sed ':a;N;$!ba;s/\n/\\n/g')
  fi
  case "$placement" in
    start) content="!$credential!$left$right" ;;
    middle) content="$left!$credential!$right" ;;
    end) content="$left$right!$credential!" ;;
    none) content="$left$right" ;;
  esac
  printf '{"tool_input":{"file_path":"src/example.txt","content":"%s"}}' "$content"
}

assert_pat_result() {
  local size="$1" placement="$2" lines="$3" expected="$4"
  make_pat_input "$size" "$placement" "$lines" > "$TMP/input.json"
  run bash -c 'cat "$1" | env CLAUDE_PROJECT_DIR="$2" bash "$3"' _ \
    "$TMP/input.json" "$ROOT" "$PAT_HOOK"
  [ "$status" -eq "$expected" ]
}

@test "PAT al inicio bloquea con 1 KB en una línea" { assert_pat_result 1024 start one 2; }
@test "PAT en medio bloquea con 70 KB en muchas líneas" { assert_pat_result 71680 middle many 2; }
@test "PAT al final bloquea con 1 MB en una línea" { assert_pat_result 1048576 end one 2; }
@test "PAT al inicio bloquea con 70 KB en una línea" { assert_pat_result 71680 start one 2; }
@test "PAT en medio bloquea con 1 MB en muchas líneas" { assert_pat_result 1048576 middle many 2; }
@test "PAT al final bloquea con 1 KB en muchas líneas" { assert_pat_result 1024 end many 2; }
@test "1 KB sin credencial pasa" { assert_pat_result 1024 none one 0; }
@test "70 KB sin credencial pasa" { assert_pat_result 71680 none many 0; }
@test "1 MB sin credencial pasa" { assert_pat_result 1048576 none one 0; }

run_pat_sin_herramientas() {
  # savia_safe_path sustituye PATH: solo SAVIA_TRUSTED_BIN_DIRS deja al hook sin jq ni python3.
  mkdir -p "$TMP/minimal-bin"
  for tool in bash cat grep sed tr timeout realpath dirname basename head cut git env mktemp rm; do
    ln -sf "$(command -v "$tool")" "$TMP/minimal-bin/$tool"
  done
  run bash -c 'cat "$1" | env SAVIA_TRUSTED_BIN_DIRS="$2" CLAUDE_PROJECT_DIR="$3" bash "$4"' _ \
    "$1" "$TMP/minimal-bin" "$ROOT" "$PAT_HOOK"
}

# El mismo entorno debe llegar al modo degradado: sin esto, el 2 puede venir de la rama con python3.
assert_modo_degradado() {
  printf '%s' '[]' > "$TMP/probe.json"
  run_pat_sin_herramientas "$TMP/probe.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"jq no disponible"* ]]
}

@test "PAT bloquea incluso al final de 1 MB sin jq ni python3" {
  assert_modo_degradado
  make_pat_input 1048576 end many > "$TMP/input.json"
  run_pat_sin_herramientas "$TMP/input.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"credential-shaped content"* ]]
}

@test "JSON no objeto bloquea PAT sin jq ni python3" {
  assert_modo_degradado
}

@test "proyecto distinto se bloquea con proyecto activo" {
  local ws input
  ws="$TMP/ws"; mkdir -p "$ws/projects/alpha" "$ws/projects/beta"
  input='{"tool_input":{"content":"referencia projects/beta/docs/"}}'
  run bash -c 'printf "%s" "$1" | env SAVIA_WORKSPACE_DIR="$2" SAVIA_ACTIVE_PROJECT=alpha bash "$3"' _ "$input" "$ws" "$ISO_HOOK"
  [ "$status" -eq 2 ]
}

@test "proyecto activo pasa con proyecto activo" {
  local ws input
  ws="$TMP/ws"; mkdir -p "$ws/projects/alpha" "$ws/projects/beta"
  input='{"tool_input":{"content":"referencia projects/alpha/docs/"}}'
  run bash -c 'printf "%s" "$1" | env SAVIA_WORKSPACE_DIR="$2" SAVIA_ACTIVE_PROJECT=alpha bash "$3"' _ "$input" "$ws" "$ISO_HOOK"
  [ "$status" -eq 0 ]
}

make_sovereignty_input() {
  local size="$1" placement="$2" lines="$3" filler credential content
  filler=$(head -c "$size" /dev/zero | tr '\000' x)
  credential="AKIA$(printf '%016d' 0)"
  case "$placement" in
    start) content="$credential $filler" ;;
    middle) content="${filler:0:size/2} $credential ${filler:size/2}" ;;
    end) content="$filler $credential" ;;
    none) content="$filler" ;;
  esac
  if [[ "$lines" == many ]]; then content=$(printf '%s' "$content" | fold -w 80 | sed ':a;N;$!ba;s/\n/\\n/g'); fi
  printf '{"tool_input":{"file_path":"src/example.txt","content":"%s"}}' "$content"
}

assert_sovereignty_result() {
  local size="$1" placement="$2" lines="$3" expected="$4"
  make_sovereignty_input "$size" "$placement" "$lines" > "$TMP/sovereignty.json"
  # Proyecto temporal: el hook escribe su auditoría en él. scripts/ y config/ son los del repo (clasificador).
  mkdir -p "$TMP/home" "$TMP/ws"
  for dir in scripts config; do [ -e "$TMP/ws/$dir" ] || ln -s "$ROOT/$dir" "$TMP/ws/$dir"; done
  # Puerto 1: sin servicio, así ni el daemon Shield ni el modelo local de la máquina deciden el resultado.
  # Un test que quiera un modelo pone el suyo en SOV_MODEL_URL.
  run bash -c 'cd "$3" && cat "$1" | env HOME="$2" CLAUDE_PROJECT_DIR="$3" SAVIA_SHIELD_PORT=1 OLLAMA_URL="$5" bash "$4"' _ \
    "$TMP/sovereignty.json" "$TMP/home" "$TMP/ws" "$SOV_HOOK" "${SOV_MODEL_URL:-http://127.0.0.1:1}"
  [ "$status" -eq "$expected" ]
  # El registro de auditoría de un bloqueo va al proyecto temporal, no al output/ del repo.
  [ "$expected" -ne 2 ] || [ -s "$TMP/ws/output/data-sovereignty-audit.jsonl" ]
}

@test "data sovereignty bloquea credencial al inicio de 1 KB" { assert_sovereignty_result 1024 start one 2; }
@test "data sovereignty bloquea credencial en medio de 70 KB multilínea" { assert_sovereignty_result 71680 middle many 2; }
@test "data sovereignty bloquea credencial al final de 1 MB multilínea" { assert_sovereignty_result 1048576 end many 2; }
@test "data sovereignty permite 1 MB sin credencial" { assert_sovereignty_result 1048576 none one 0; }
# En medio de 1 MB la credencial queda fuera de los 20 000 caracteres del clasificador y aún hay ~500 KB
# sin leer: una tubería a grep -q muere por SIGPIPE siempre, no solo casi siempre como con 70 KB.
@test "data sovereignty bloquea credencial en medio de 1 MB multilínea" { assert_sovereignty_result 1048576 middle many 2; }

# Doble lento de Ollama en un puerto libre: $1 segundos por tramo. Deja la dirección en MODEL_URL.
start_slow_model() {
  printf '%s\n' \
    'import http.server, json, sys, time' \
    'delay = float(sys.argv[2])' \
    'class H(http.server.BaseHTTPRequestHandler):' \
    '    def reply(self, obj):' \
    '        body = json.dumps(obj).encode()' \
    '        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers()' \
    '        self.wfile.write(body)' \
    '    def do_GET(self): self.reply({})' \
    '    def do_POST(self):' \
    '        self.rfile.read(int(self.headers.get("Content-Length", 0))); time.sleep(delay)' \
    '        verdict = {"label": "public", "confidence": 0.9}' \
    '        self.reply({"response": json.dumps(verdict), "prompt_eval_count": 100})' \
    '    def log_message(self, *a): pass' \
    's = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)' \
    'open(sys.argv[1], "w").write(str(s.server_port))' \
    's.serve_forever()' > "$TMP/model.py"
  python3 -I "$TMP/model.py" "$TMP/model-port" "$1" 3>&- &
  DAEMON_PID=$!
  for _ in $(seq 50); do [ -s "$TMP/model-port" ] && break; sleep 0.1; done
  [ -s "$TMP/model-port" ]
  MODEL_URL="http://127.0.0.1:$(cat "$TMP/model-port")"
  curl -sf "$MODEL_URL/api/tags" >/dev/null
}

@test "data sovereignty no consulta un modelo local del entorno" {
  # Un modelo más lento que el plazo del control: el resultado de la suite no puede depender de él.
  start_slow_model 20
  export OLLAMA_URL="$MODEL_URL"
  assert_sovereignty_result 1024 none one 0
}

@test "data sovereignty con modelo local bloquea 1 MB limpio que no cabe en el plazo y lo dice" {
  # Con modelo, el contenido se clasifica entero: 3 s por tramo no caben en el plazo del control.
  start_slow_model 3
  SOV_MODEL_URL="$MODEL_URL" assert_sovereignty_result 1048576 none one 2
  [[ "$output" == *"no se pudo clasificar en el tiempo"* ]]
}

@test "data sovereignty no consulta un daemon Shield del entorno" {
  # Daemon local que bloquea todo: el veredicto de la suite no puede depender de él.
  printf '%s\n' \
    'import http.server, sys' \
    'class H(http.server.BaseHTTPRequestHandler):' \
    '    def reply(self):' \
    '        body = b"{\"verdict\":\"BLOCK\",\"entities\":[]}"' \
    '        self.send_response(200); self.send_header("Content-Length", str(len(body))); self.end_headers()' \
    '        self.wfile.write(body)' \
    '    def do_GET(self): self.reply()' \
    '    def do_POST(self):' \
    '        self.rfile.read(int(self.headers.get("Content-Length", 0))); self.reply()' \
    '    def log_message(self, *a): pass' \
    's = http.server.HTTPServer(("127.0.0.1", 0), H)' \
    'open(sys.argv[1], "w").write(str(s.server_port))' \
    's.serve_forever()' > "$TMP/daemon.py"
  python3 -I "$TMP/daemon.py" "$TMP/port" 3>&- &
  DAEMON_PID=$!
  for _ in $(seq 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
  [ -s "$TMP/port" ]
  SAVIA_SHIELD_PORT="$(cat "$TMP/port")"; export SAVIA_SHIELD_PORT
  curl -sf "http://127.0.0.1:$SAVIA_SHIELD_PORT/health" >/dev/null
  assert_sovereignty_result 1024 none one 0
}
