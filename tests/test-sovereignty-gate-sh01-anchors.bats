#!/usr/bin/env bats
# SE-453 S27 resto S6 — la lista SH01 de data-sovereignty-gate.sh debe anclar
# las entradas: un dato real que EMPIEZA como un token de codigo permitido
# (nombre de organizacion, frase) no puede bajar de BLOCK a WARN.
# Entidades inventadas; nunca clientes reales.
#
# Daemon falso: sirve /health y /gate con un veredicto BLOCK y las entidades
# indicadas en FAKE_ENTITIES (una por linea, texto literal).

GATE="$BATS_TEST_DIRNAME/../.claude/hooks/data-sovereignty-gate.sh"

setup() {
  command -v jq >/dev/null || skip "jq requerido"
  command -v python3 >/dev/null || skip "python3 requerido"
  WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK/home/.savia" "$WORK/proj"
  PORT=$((20000 + RANDOM % 20000))
  cat > "$WORK/fake-daemon.py" <<'PYEOF'
import json, os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

ents = [e for e in os.environ.get("FAKE_ENTITIES", "").split("\n") if e]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def _send(self, body):
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        self._send({"status": "ok"})
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        self.rfile.read(n)
        self._send({"verdict": "BLOCK",
                    "entities": [{"type": "ORG", "text": t} for t in ents]})

HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PYEOF
}

teardown() {
  [[ -n "${DAEMON_PID:-}" ]] && kill "$DAEMON_PID" 2>/dev/null || true
  # P1-1 de la revision: ningun daemon falso de este test puede sobrevivirle
  # (un huerfano cuelga bats y falsea las aserciones siguientes).
  sleep 0.2
  local left
  left=$(pgrep -f "$WORK/fake-daemon.py" || true)
  if [[ -n "$left" ]]; then
    kill $left 2>/dev/null || true
    echo "daemon falso huerfano: $left" >&2
    return 1
  fi
}

# run_gate <ruta> <entidad...>
run_gate() {
  local path="$1"; shift
  local ents
  ents=$(printf '%s\n' "$@")
  # Una llamada = un daemon propio: se mata el anterior y se elige puerto nuevo.
  if [[ -n "${DAEMON_PID:-}" ]]; then
    kill "$DAEMON_PID" 2>/dev/null || true
    wait "$DAEMON_PID" 2>/dev/null || true
  fi
  PORT=$((20000 + RANDOM % 20000))
  FAKE_ENTITIES="$ents" python3 "$WORK/fake-daemon.py" "$PORT" &
  DAEMON_PID=$!
  local i
  for i in $(seq 1 50); do
    curl -sf --max-time 1 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break
    sleep 0.1
  done
  local input
  input=$(jq -n --arg p "$path" '{tool_name:"Write",tool_input:{file_path:$p,content:"x = 1"}}')
  run env HOME="$WORK/home" CLAUDE_PROJECT_DIR="$WORK/proj" \
    SAVIA_SHIELD_PORT="$PORT" SAVIA_SHIELD_ENABLED=true \
    bash "$GATE" <<<"$input"
}

# --- Casos positivos: datos reales con prefijo permitido NO se allowlistean ---

@test "SH01 anclado: 'Microsoft Iberica Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "Microsoft Iberica Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'APIs del Banco Ficticio' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "APIs del Banco Ficticio"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'REST Ficticia Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "REST Ficticia Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'SDK Consultores Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "SDK Consultores Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'Selenium Ficticia Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "Selenium Ficticia Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'Dedup Ficticia SA' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "Dedup Ficticia SA"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: host interno con puerto 'srv.bancoficticio.corp:8443' BLOQUEADO" {
  run_gate "/srv/app/mod.py" "srv.bancoficticio.corp:8443"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'Banco Ficticio host:8080' BLOQUEADO" {
  run_gate "/srv/app/mod.py" "Banco Ficticio host:8080"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'HTTP Soluciones Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "HTTP Soluciones Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'Chrome Logistica Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "Chrome Logistica Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: 'github Consultores Demo' en .py sigue BLOQUEADO" {
  run_gate "/srv/app/mod.py" "github Consultores Demo"
  [ "$status" -eq 2 ]
}

@test "SH01 anclado: una entidad de organizacion mezclada con codigo bloquea" {
  run_gate "/srv/app/mod.py" "urllib.parse" "Microsoft Iberica Demo"
  [ "$status" -eq 2 ]
}

# --- Casos negativos: codigo legitimo sigue permitido ---

@test "SH01 permitido: urllib.parse sigue permitido" {
  run_gate "/srv/app/mod.py" "urllib.parse"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: System.IO sigue permitido" {
  run_gate "/srv/app/mod.py" "System.IO"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: ValueError sigue permitido" {
  run_gate "/srv/app/mod.py" "ValueError"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: Microsoft.Extensions.Logging y Azure.Storage.Blobs" {
  run_gate "/srv/app/mod.py" "Microsoft.Extensions.Logging" "Azure.Storage.Blobs"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: puertos de desarrollo solos o con localhost/127.0.0.1" {
  run_gate "/srv/app/mod.py" "8080" "localhost:8443" "127.0.0.1:9222" "0.0.0.0:9223" ":8080" "port=8443"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: identificadores de codigo habituales (P2-1 de la revision)" {
  run_gate "/srv/app/mod.py" "datetime.now()" "System.LinkTypes.Hierarchy-Forward" \
    "Hierarchy-Forward" "System.Collections.Generic.List<T>" "HTTPServer" \
    "APIRouter" "RESTful" "ChromeDriver" "github.com" "websocket-client" "Dedupe"
  [ "$status" -eq 0 ]
}

@test "SH01 prohibido: organizacion 'Amazon.com' con prefijo permitido BLOQUEADA" {
  run_gate "/srv/app/mod.py" "Amazon.com"
  [ "$status" -eq 2 ]
}

@test "SH01 prohibido: 'Microsoft.Com' (TLD con mayuscula) BLOQUEADA" {
  run_gate "/srv/app/mod.py" "Microsoft.Com"
  [ "$status" -eq 2 ]
}

@test "SH01 prohibido: 'Google.org' y 'Azure.io' BLOQUEADAS" {
  run_gate "/srv/app/mod.py" "Google.org"
  [ "$status" -eq 2 ]
  run_gate "/srv/app/mod.py" "Azure.io"
  [ "$status" -eq 2 ]
}

@test "SH01 prohibido: 'Acme.org' y 'Foo.net' como entidad BLOQUEADAS" {
  run_gate "/srv/app/mod.py" "Acme.org"
  [ "$status" -eq 2 ]
  run_gate "/srv/app/mod.py" "Foo.net"
  [ "$status" -eq 2 ]
}

@test "SH01 aislamiento: dos llamadas seguidas hablan con daemons distintos" {
  run_gate "/srv/app/mod.py" "System.IO"
  [ "$status" -eq 0 ]
  run_gate "/srv/app/mod.py" "Amazon.com"
  [ "$status" -eq 2 ]
}

@test "SH01 prohibido: organizacion con TLD mezclada con codigo bloquea" {
  run_gate "/srv/app/mod.py" "System.IO" "Amazon.com"
  [ "$status" -eq 2 ]
}

@test "SH01 permitido: namespaces cuyo ultimo segmento coincide con un TLD (System.IO, System.Net)" {
  run_gate "/srv/app/mod.py" "System.IO" "System.Net" "System.Net.Http" "System.IO.Compression"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido (P2-1): namespaces .NET que acaban en AI/App en mayuscula" {
  run_gate "/srv/app/mod.py" "Microsoft.Extensions.AI" "Azure.AI" "Microsoft.AspNetCore.App"
  [ "$status" -eq 0 ]
}

@test "SH01 prohibido (P2-1): 'Amazon.COM' (TLD en mayusculas) sigue BLOQUEADA" {
  run_gate "/srv/app/mod.py" "Amazon.COM"
  [ "$status" -eq 2 ]
}

@test "SH01 permitido: 'github.com' (lista explicita) y namespaces largos siguen permitidos" {
  run_gate "/srv/app/mod.py" "Microsoft.Extensions.Logging" "github.com"
  [ "$status" -eq 0 ]
}

@test "SH01 permitido: HTTP, API, SDK y Chrome como token completo" {
  run_gate "/srv/app/mod.py" "HTTP" "API" "SDK" "Chrome"
  [ "$status" -eq 0 ]
}
