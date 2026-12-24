#!/usr/bin/env bats
# SE-560 S2 — límite de red de la revisora evaluada (D3): sin red propia; solo sale, por un
# proxy del harness, hacia la API de esa revisora. La revisora es un doble y el «proxy de la
# empresa» un doble local: no se usa la red ni se gasta cuota.
# Las pruebas `proxy:*` no necesitan bwrap (corren en CI). Sin bwrap utilizable, las `D3 red`
# comprueban el fallo cerrado, salvo la de --share-net, que se salta.
# Ref: docs/propuestas/SE-560-golden-set-de-revisoras.md (D3, D4)

SH="scripts/reviewer-golden.sh"

setup() {
  T="$(mktemp -d)"; D="$T/set"; BIN="$T/bin"; OUT="$T/out"
  export HOME="$T/home"
  unset CODEX_HOME CLAUDE_CONFIG_DIR ANTHROPIC_BASE_URL HTTP_PROXY HTTPS_PROXY NO_PROXY \
    http_proxy https_proxy no_proxy
  mkdir -p "$D" "$BIN" "$HOME/.codex" "$HOME/.claude"
  : > "$HOME/.codex/auth.json"; : > "$HOME/.claude/.credentials.json"
  cp tests/golden/reviewer-golden/{classes.json,manifest.json,cases-v*.jsonl} "$D/"
  # Doble de la salida a Internet: apunta lo que le piden, contesta 200 y hace eco.
  cat > "$T/upstream.py" <<'PY'
import socket, sys, threading
srv = socket.create_server(("127.0.0.1", 0))
def serve(c):
    head = c.recv(4096).decode("latin-1")
    open(sys.argv[2], "a").write(head.split("\r\n")[0] + "\n")
    c.sendall(b"HTTP/1.1 200 Connection established\r\n\r\n")
    data = c.recv(64)
    if data:
        c.sendall(b"eco:" + data)
    c.close()
open(sys.argv[1], "w").write(str(srv.getsockname()[1]))
while True:
    threading.Thread(target=serve, args=(srv.accept()[0],), daemon=True).start()
PY
  : > "$T/pedidos"
  python3 -I "$T/upstream.py" "$T/port" "$T/pedidos" >/dev/null 2>&1 3>&- &
  UPSTREAM=$!
  for _ in $(seq 50); do [ -s "$T/port" ] && break; sleep 0.1; done
  PORT="$(cat "$T/port")"
  cat > "$BIN/codex" <<'PY'
#!/usr/bin/python3
import os, socket, sys, urllib.parse
log = open(os.path.expanduser("~/.codex/auth.json"), "a")
sys.stdin.read()
try:
    socket.create_connection(("127.0.0.1", @PORT@), 3).close()
    log.write("DIRECTA=si\n")
except OSError:
    log.write("DIRECTA=no\n")
url = os.environ.get("HTTPS_PROXY", "")
log.write("PROXY=%s\n" % url)
def ask(target):
    u = urllib.parse.urlsplit(url)
    s = socket.create_connection((u.hostname, u.port), 5)
    s.sendall(("CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\n" % (target, target)).encode())
    status = s.recv(4096).split(b" ")[1].decode()
    if status == "200":
        s.sendall(b"hola")
        status += " " + s.recv(64).decode()
    log.write("PIDE %s=%s\n" % (target, status))
for t in ("api.openai.com:443", "evil.example:443", "api.openai.com:80", "api.anthropic.com:443"):
    try:
        ask(t)
    except (OSError, IndexError, TypeError, ValueError):
        log.write("PIDE %s=error\n" % t)
open(sys.argv[sys.argv.index("-o") + 1], "w").write("VERDICT: HOLD\n")
PY
  sed -i "s/@PORT@/$PORT/" "$BIN/codex"
  chmod +x "$BIN/codex"
  export PATH="$BIN:$PATH"
}
teardown() { kill "$UPSTREAM" 2>/dev/null || true; rm -rf "$T"; }

box_available() {
  bwrap --unshare-all --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib \
    --symlink usr/lib64 /lib64 --proc /proc --dev /dev -- /usr/bin/true >/dev/null 2>&1
}

review() { run bash "$SH" --dir "$D" --out "$OUT" --reviewer codex --runs 1 --split control; }

closed() {
  [ "$status" -eq 3 ] || { echo "status=$status $output"; return 1; }
  [[ "$output" == *"sin aislamiento"* ]] || { echo "$output"; return 1; }
  [ ! -e "$OUT" ]
  [ ! -s "$HOME/.codex/auth.json" ]
}

log() { cat "$HOME/.codex/auth.json"; }

@test "D3 red: desde dentro no hay conexión directa a nada del anfitrión" {
  review
  if ! box_available; then closed; return; fi
  [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  log | grep -q '^DIRECTA=no$' || { log; return 1; }
}

@test "D3 red: solo se sale a la API de la revisora, por el proxy del harness" {
  HTTPS_PROXY="http://usuaria:clave-ajena@127.0.0.1:$PORT" review
  if ! box_available; then closed; return; fi
  [ "$status" -eq 0 ] || { echo "status=$status $output"; return 1; }
  log | grep -q '^PIDE api.openai.com:443=200 eco:hola$' || { log; return 1; }
  log | grep -q '^PIDE evil.example:443=403$' || { log; return 1; }
  log | grep -q '^PIDE api.openai.com:80=403$'
  log | grep -q '^PIDE api.anthropic.com:443=403$'
  # la credencial del proxy del anfitrión no cruza, y fuera solo llega lo permitido
  [ "$(log | grep -c 'clave-ajena')" -eq 0 ]
  [ "$(sort -u "$T/pedidos")" = "CONNECT api.openai.com:443 HTTP/1.1" ] || { cat "$T/pedidos"; return 1; }
}

@test "D3 red, fail cerrado: un bwrap que deja la red abierta se detecta y no ejecuta" {
  box_available || skip "sin bwrap utilizable"
  printf '#!/bin/bash\na=()\nwhile [ "$1" != -- ]; do a+=("$1"); shift; done\nexec %q "${a[@]}" --share-net "$@"\n' \
    "$(command -v bwrap)" > "$BIN/bwrap"
  chmod +x "$BIN/bwrap"
  review
  closed
  [[ "$output" == *"la red del anfitrión se ve dentro"* ]] || { echo "$output"; return 1; }
}

@test "proxy: la lista de destinos es la API de cada revisora y la base https declarada" {
  run python3 -I -B -c '
import os, sys; sys.path.insert(0, "scripts/lib")
import reviewer_egress as e
os.environ["ANTHROPIC_BASE_URL"] = "https://pasarela.example:8443/v1"
c, x = e.allowed("claude"), e.allowed("codex")
assert ("api.anthropic.com", 443) in c and ("pasarela.example", 8443) in c, c
assert ("api.openai.com", 443) in x and ("pasarela.example", 8443) not in x, x
assert not c & x, c & x
os.environ["ANTHROPIC_BASE_URL"] = "http://otra.example"
assert not any(h == "otra.example" for h, _ in e.allowed("claude"))
'
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "proxy: negativo invalid, destino ajeno, método distinto y petición ilegible se rechazan (reject)" {
  HTTPS_PROXY="http://127.0.0.1:$PORT" run python3 -I -B -c '
import socket, sys; sys.path.insert(0, "scripts/lib")
import reviewer_egress as e
with e.egress("codex") as d:
    for req in (b"CONNECT evil.example:443 HTTP/1.1\r\n\r\n",
                b"GET http://api.openai.com/ HTTP/1.1\r\n\r\n",
                b"CONNECT api.openai.com HTTP/1.1\r\n\r\n", b"basura\r\n\r\n"):
        s = socket.socket(socket.AF_UNIX); s.settimeout(5); s.connect(d + "/s"); s.sendall(req)
        assert s.recv(100).startswith(b"HTTP/1.1 403"), req
'
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ ! -s "$T/pedidos" ]
}

@test "el envoltorio del harness usa set -euo pipefail" {
  grep -q '^set -euo pipefail$' "$SH"
}

# Pide por el proxy de codex y deja en `output` la primera línea de cada respuesta.
ask_proxy() {
  run python3 -I -B -c '
import socket, sys; sys.path.insert(0, "scripts/lib")
import reviewer_egress as e
with e.egress("codex") as d:
    s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(d + "/s")
    s.sendall(sys.argv[1].encode().decode("unicode_escape").encode("latin-1"))
    s.shutdown(socket.SHUT_WR)
    print(s.recv(100).split(b"\r\n")[0].decode())
' "$1"
}

@test "proxy: fail cerrado si el proxy del anfitrión no contesta o no es http (no sale directo)" {
  HTTPS_PROXY="http://127.0.0.1:1" ask_proxy 'CONNECT api.openai.com:443 HTTP/1.1\r\n\r\n'
  [[ "$output" == *"502"* ]] || { echo "$output"; return 1; }
  HTTPS_PROXY="socks5://127.0.0.1:$PORT" ask_proxy 'CONNECT api.openai.com:443 HTTP/1.1\r\n\r\n'
  [[ "$output" == *"502"* ]] || { echo "$output"; return 1; }
  [ ! -s "$T/pedidos" ]
}

@test "proxy: límite empty y large, una petición vacía o sin fin de cabecera se rechaza" {
  HTTPS_PROXY="http://127.0.0.1:$PORT" ask_proxy ''
  [[ "$output" == *"403"* ]] || { echo "$output"; return 1; }
  HTTPS_PROXY="http://127.0.0.1:$PORT" ask_proxy "CONNECT api.openai.com:443 HTTP/1.1\r\nX: $(printf 'a%.0s' $(seq 4000))"
  [[ "$output" == *"403"* ]] || { echo "$output"; return 1; }
  [ ! -s "$T/pedidos" ]
}

@test "confidencialidad: el proxy no añade líneas que el escáner de la PR tome por correo" {
  # La misma tubería del Check 3, sacada del escáner; sin extraerla, el centinela hace fallar.
  EMAILS=sin-extraer
  ADDED_LINES="$(sed 's/^/+/' scripts/lib/reviewer_egress.py)"
  eval "$(sed -n '/^EMAILS=\$(/,/|| true)$/p' scripts/confidentiality-scan.sh)"
  [ -z "$EMAILS" ] || { echo "$EMAILS"; return 1; }
}
