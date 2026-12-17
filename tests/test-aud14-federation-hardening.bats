#!/usr/bin/env bats
# AUD14 federation — hallazgos de la auditoría independiente de Codex:
# P1 export N2 sin política, P2 path traversal en IDs, P2 inyección YAML
# en import. Cada test falla contra el código previo al arreglo.

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  FED="$REPO_ROOT/scripts/learning-federate.sh"
  TMPD="$(mktemp -d)"
  mkdir -p "$TMPD/vault/learning" "$TMPD/out"
  export SCL_VAULT_DIR="$TMPD/vault"
  export SCL_PROPOSALS_DIR="$TMPD/out"
  # Receptor que registra cualquier POST recibido
  cat > "$TMPD/rx.py" <<'PY'
import http.server, sys
log = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get('Content-Length', '0'))
        open(log, 'ab').write(self.rfile.read(n) + b'\n')
        self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers()
        self.wfile.write(b'{"path":"x"}')
    def do_GET(self):
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', int(sys.argv[2])), H).serve_forever()
PY
  PORT=$(python3 -c "import socket;s=socket.socket();s.bind(('127.0.0.1',0));print(s.getsockname()[1])")
  : > "$TMPD/rx.log"
  python3 "$TMPD/rx.py" "$TMPD/rx.log" "$PORT" >/dev/null 2>&1 &
  RX_PID=$!
  for _ in $(seq 1 30); do curl -s --max-time 1 "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; sleep 0.1; done
}

teardown() {
  kill "$RX_PID" 2>/dev/null || true
  rm -rf "$TMPD"
}

mk_lesson() { # id confidentiality
  {
    echo "---"
    echo "type: learning"
    echo "learning:"
    echo "  id: $1"
    echo "  origin: o"
    echo "  trigger: t"
    echo "  target: criterio"
    echo "  evidence_hash: h"
    [[ -n "${2:-}" ]] && echo "confidentiality: $2"
    echo "---"
    echo
    echo "## Diagnóstico"
    echo
    echo "d"
    echo
    echo "## Cambio propuesto"
    echo
    echo "c"
    echo
    echo "## Origen"
    echo
    echo "o"
  } > "$TMPD/vault/learning/$1.md"
}

@test "P1: --share rechaza N2 por defecto y no envía nada" {
  mk_lesson les-n2 N2
  run bash "$FED" --share les-n2 --to "http://127.0.0.1:$PORT"
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P1: --share rechaza lección sin campo confidentiality (fail-closed)" {
  mk_lesson les-none ""
  run bash "$FED" --share les-none --to "http://127.0.0.1:$PORT"
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P1: --share envía N1 sin opt-in" {
  mk_lesson les-n1 N1
  run bash "$FED" --share les-n1 --to "http://127.0.0.1:$PORT"
  [ "$status" -eq 0 ]
  [ -s "$TMPD/rx.log" ]
}

@test "P1: --share envía N2 solo con opt-in explícito --allow-confidentiality N2" {
  mk_lesson les-n2 N2
  run bash "$FED" --share les-n2 --to "http://127.0.0.1:$PORT" --allow-confidentiality N2
  [ "$status" -eq 0 ]
  [ -s "$TMPD/rx.log" ]
}

@test "P1: N3 nunca sale aunque se pida N2" {
  mk_lesson les-n3 N3
  run bash "$FED" --share les-n3 --to "http://127.0.0.1:$PORT" --allow-confidentiality N2
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P2: --share rechaza id con ../ y no envía fichero externo" {
  mk_lesson les-ok N1
  printf 'SECRETO-EXTERNO\nconfidentiality: N1\n' > "$TMPD/vault/secreto.md"
  run bash "$FED" --share "../secreto" --to "http://127.0.0.1:$PORT" --allow-confidentiality N2
  [ "$status" -eq 2 ]
  ! grep -q SECRETO-EXTERNO "$TMPD/rx.log"
}

@test "P2: --import rechaza id con ../ y no escribe fuera de OUTPUT_DIR" {
  mk_lesson les-ok N1
  run bash "$FED" --import "../escapa" --output-dir "$TMPD/out"
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/escapa.md" ]
}

@test "P2: --import con valor CR/LF embebido no inyecta claves YAML" {
  mk_lesson les-inj N1
  # CR crudo a mitad de línea: YAML 1.1 lo trata como salto de línea
  sed -i 's/^  origin: o$/  origin: o\rlifecycle: active/' "$TMPD/vault/learning/les-inj.md"
  run bash "$FED" --import les-inj --output-dir "$TMPD/out"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^lifecycle:' "$TMPD/out/les-inj.md")" -eq 1 ]
  [ "$(grep -c '^provenance:' "$TMPD/out/les-inj.md")" -eq 1 ]
  ! grep -q $'\r' "$TMPD/out/les-inj.md"
}

@test "P2: --import neutraliza valores que empiezan por indicadores YAML" {
  mk_lesson les-yaml N1
  sed -i 's/^  target: criterio$/  target: "x\\ny: z"/' "$TMPD/vault/learning/les-yaml.md"
  run bash "$FED" --import les-yaml --output-dir "$TMPD/out"
  [ "$status" -eq 0 ]
  python3 - "$TMPD/out/les-yaml.md" <<'PY'
import sys, re
fm = open(sys.argv[1]).read().split('---')[1]
keys = [l.split(':')[0] for l in fm.splitlines() if l and not l.startswith(' ')]
assert keys.count('provenance') == 1 and 'y' not in keys, keys
PY
}

@test "P1 (Codex): --share rechaza confidentiality duplicada N1 + N3" {
  mk_lesson les-dup N1
  sed -i 's/^confidentiality: N1$/confidentiality: N1\nconfidentiality: N3/' "$TMPD/vault/learning/les-dup.md"
  run bash "$FED" --share les-dup --to "http://127.0.0.1:$PORT"
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P1 (Codex): --share rechaza confidentiality duplicada con sangría" {
  mk_lesson les-dup2 N1
  sed -i 's/^confidentiality: N1$/confidentiality: N1\n  confidentiality: N3/' "$TMPD/vault/learning/les-dup2.md"
  run bash "$FED" --share les-dup2 --to "http://127.0.0.1:$PORT"
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P2 (Codex): --share rechaza symlink que apunta fuera de learning/" {
  mkdir -p "$TMPD/outside"
  printf -- '---\nconfidentiality: N1\n---\nsecreto-externo\n' > "$TMPD/outside/x.md"
  ln -s "$TMPD/outside/x.md" "$TMPD/vault/learning/les-link.md"
  run bash "$FED" --share les-link --to "http://127.0.0.1:$PORT"
  [ "$status" -ne 0 ]
  [ ! -s "$TMPD/rx.log" ]
}

@test "P2 (Codex): --import rechaza symlink que apunta fuera de learning/" {
  printf -- '---\nlearning:\n  id: x\n---\nsecreto-externo\n' > "$TMPD/outside-i.md"
  ln -s "$TMPD/outside-i.md" "$TMPD/vault/learning/les-link.md"
  run bash "$FED" --import les-link
  [ "$status" -ne 0 ]
  ! grep -rq secreto-externo "$TMPD/out"
}
