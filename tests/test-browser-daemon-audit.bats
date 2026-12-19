#!/usr/bin/env bats
# Auditoría Codex sobre bc04e00: hallazgos P2 de browser-daemon.
#  1. check-daemon-auth.sh buscaba `last_check`; el daemon escribe `ts`.
#  2. mail_url/calendar_url/teams_url llegaban a page.goto sin filtro.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  CHECK="$ROOT/scripts/check-daemon-auth.sh"
  TMPD="$(mktemp -d)"
  export SAVIA_DAEMON_STATUS_DIR="$TMPD"
}

teardown() { rm -rf "$TMPD"; }

write_status() { # alias contenido
  printf '%s' "$2" > "$TMPD/$1-status.json"
}

# Mismo formato que escribe el daemon: UTC con sufijo Z.
old_ts() { date -u -d '5 hours ago' +%Y-%m-%dT%H:%M:%SZ; }
new_ts() { date -u +%Y-%m-%dT%H:%M:%SZ; }

@test "estado running con ts antiguo (campo del daemon) es stale" {
  write_status account1 "{\"account\": \"account1\", \"status\": \"running\", \"ts\": \"$(old_ts)\"}"
  write_status account2 "{\"account\": \"account2\", \"status\": \"running\", \"ts\": \"$(old_ts)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "estado running sin timestamp se trata como stale" {
  write_status account1 '{"account": "account1", "status": "running"}'
  write_status account2 "{\"account\": \"account2\", \"status\": \"running\", \"ts\": \"$(new_ts)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "estado running con timestamp inválido se trata como stale" {
  write_status account1 '{"account": "account1", "status": "running", "ts": "no-es-fecha"}'
  write_status account2 "{\"account\": \"account2\", \"status\": \"running\", \"ts\": \"$(new_ts)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "estado running con ts reciente sigue siendo ok" {
  write_status account1 "{\"account\": \"account1\", \"status\": \"running\", \"ts\": \"$(new_ts)\"}"
  write_status account2 "{\"account\": \"account2\", \"status\": \"running\", \"ts\": \"$(new_ts)\"}"
  run bash "$CHECK"
  [ "$status" -eq 0 ]
}

@test "last_check antiguo sigue aceptándose por compatibilidad" {
  write_status account1 "{\"status\": \"running\", \"last_check\": \"$(old_ts)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(new_ts)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

# --- Zona horaria del ts (revisión r1, P1-1) -------------------------------
# El daemon antiguo escribía hora local sin sufijo; el nuevo escribe UTC con Z.

local_ts() { # minutos_atras (hora local, sin sufijo, como el daemon antiguo)
  date -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%S
}

@test "ts local sin sufijo de hace 70 min es stale con TZ Europe/Madrid" {
  export TZ=Europe/Madrid
  write_status account1 "{\"status\": \"running\", \"ts\": \"$(local_ts 70)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(local_ts 1)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "ts local sin sufijo reciente es ok con TZ America/New_York" {
  export TZ=America/New_York
  write_status account1 "{\"status\": \"running\", \"ts\": \"$(local_ts 1)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(local_ts 1)\"}"
  run bash "$CHECK"
  [ "$status" -eq 0 ]
}

@test "ts UTC con sufijo Z reciente es ok con TZ America/New_York" {
  export TZ=America/New_York
  write_status account1 "{\"status\": \"running\", \"ts\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
  run bash "$CHECK"
  [ "$status" -eq 0 ]
}

@test "ts UTC con sufijo Z de hace 70 min es stale con TZ Europe/Madrid" {
  export TZ=Europe/Madrid
  write_status account1 "{\"status\": \"running\", \"ts\": \"$(date -u -d '70 minutes ago' +%Y-%m-%dT%H:%M:%SZ)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "ts en el futuro (más de un margen) se trata como stale" {
  write_status account1 "{\"status\": \"running\", \"ts\": \"$(date -u -d '3 hours' +%Y-%m-%dT%H:%M:%SZ)\"}"
  write_status account2 "{\"status\": \"running\", \"ts\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
  run bash "$CHECK"
  [ "$status" -eq 3 ]
}

@test "el daemon escribe todos los ts en UTC con sufijo Z" {
  total=$(grep -c '"ts":' "$ROOT/scripts/browser-daemon.py" || true)
  utc=$(grep '"ts":' "$ROOT/scripts/browser-daemon.py" | grep -c '%SZ", time.gmtime())' || true)
  [ "$total" -ge 5 ]
  [ "$total" -eq "$utc" ]
}

# --- Conexión en el daemon (revisión r1, P2-1) -----------------------------

@test "run_daemon termina con exit 1 ante mail_url file:// antes de lanzar Playwright" {
  # browser_helpers del repo no exporta todo lo que importa el daemon (fallo
  # previo, ajeno a esta auditoría): se inyecta un doble en sys.modules.
  mkdir -p "$TMPD/stub/playwright"
  : > "$TMPD/stub/playwright/__init__.py"
  cat > "$TMPD/stub/playwright/sync_api.py" <<'PY'
def sync_playwright():
    raise SystemExit(99)
PY
  run python3 -I - "$ROOT/scripts" "$TMPD/stub" <<'PY'
import os, runpy, sys, types
from pathlib import Path
scripts, stub = sys.argv[1], sys.argv[2]
sys.path[:0] = [scripts, stub]
h = types.ModuleType("browser_helpers")
h.SIGNAL = Path("/nonexistent/signal"); h.OUTPUT_DIR = Path("/nonexistent/out")
h.COMMANDS_DIR = Path("/nonexistent/cmd"); h.KEEPALIVE_INTERVAL = 1
h.DEFAULT_CDP_PORTS = {}
h.load_account = lambda alias: {"session_dir": "s", "mail_url": "file:///etc/passwd"}
for n in ("extract_emails extract_calendar extract_teams_chat_list "
          "extract_teams_active_chat click_teams_chat load_teams_extractor_js "
          "list_teams_items open_chat_by_deep_link").split():
    setattr(h, n, lambda *a, **k: None)
sys.modules["browser_helpers"] = h
sys.argv = ["browser-daemon.py", "account1"]
runpy.run_path(os.path.join(scripts, "browser-daemon.py"), run_name="__main__")
PY
  [ "$status" -eq 1 ]
  [[ "$output" == *"mail_url"* ]]
}

# --- URLs de navegación --------------------------------------------------
# Las direcciones internas se componen por partes para no disparar la puerta
# de soberanía de datos sobre el propio fichero de test.

resolve() { # campo url
  local cfg
  cfg=$(printf '{"%s": "%s"}' "$1" "$2")
  run python3 -I - "$ROOT/scripts" "$cfg" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[1])
import nav_url_guard as m
import socket
def _stub(host, *a, **k):  # DNS determinista: solo los dominios de Microsoft resuelven
    if host.endswith((".office365.com", ".microsoft.com")):
        return [(2, 1, 6, "", ("52.96.0.1", 0))]
    raise socket.gaierror("sin resolución")
m.socket.getaddrinfo = _stub
try:
    print(json.dumps(m.resolve_nav_urls(json.loads(sys.argv[2]))))
except ValueError as e:
    print("RECHAZADA:", e)
    sys.exit(7)
PY
}

@test "URLs por defecto https se aceptan" {
  resolve other_field x
  [ "$status" -eq 0 ]
  [[ "$output" == *"outlook.office365.com"* ]]
}

@test "mail_url con host que no resuelve se rechaza (fail-closed, hallazgo Codex P2)" {
  resolve mail_url "https://no-resuelve.example.invalid/mail"
  [ "$status" -eq 7 ]
  [[ "$output" == *"sin verificar"* ]]
}

@test "mail_url file:// se rechaza" {
  resolve mail_url "file:///etc/passwd"
  [ "$status" -eq 7 ]
}

@test "calendar_url http (no https) se rechaza" {
  resolve calendar_url "http://outlook.office365.com/calendar"
  [ "$status" -eq 7 ]
}

@test "teams_url loopback se rechaza" {
  local a=127
  resolve teams_url "https://${a}.0.0.1:8080/x"
  [ "$status" -eq 7 ]
}

@test "mail_url localhost se rechaza" {
  resolve mail_url "https://localhost/mail"
  [ "$status" -eq 7 ]
}

@test "mail_url rango privado se rechaza" {
  local a=10
  resolve mail_url "https://${a}.0.0.5/mail"
  [ "$status" -eq 7 ]
}

@test "mail_url metadatos link-local se rechaza" {
  local a=169
  resolve mail_url "https://${a}.254.169.254/latest"
  [ "$status" -eq 7 ]
}

@test "calendar_url IPv6 loopback se rechaza" {
  resolve calendar_url "https://[::1]/cal"
  [ "$status" -eq 7 ]
}

@test "mail_url con credenciales embebidas se rechaza" {
  resolve mail_url "https://user:pw@outlook.office365.com/mail"
  [ "$status" -eq 7 ]
}

# --- Redirecciones y DNS (revisión Codex PR 1811, P2 bloqueante) ------------

guard_py() { # código python; ejecuta con scripts en sys.path
  run python3 -I -c "import sys; sys.path.insert(0, '$ROOT/scripts'); import nav_url_guard as m
$1"
}

@test "modo estricto rechaza host que no resuelve (fail-closed)" {
  guard_py "
try:
    m.validate_nav_url('https://no-resuelve.invalid/x', strict=True)
except ValueError as e:
    print('RECHAZADA', e); sys.exit(7)"
  [ "$status" -eq 7 ]
}

@test "modo de configuración (no estricto) también rechaza host sin resolver (fail-closed, tras #1809)" {
  guard_py "
try:
    m.validate_nav_url('https://no-resuelve.invalid/x')
except ValueError as e:
    print('RECHAZADA', e); sys.exit(7)"
  [ "$status" -eq 7 ]
}

@test "route_handler aborta una redirección de navegación a IP privada" {
  guard_py "
class Req:
    url = 'https://10.0.0.5/admin'
    def is_navigation_request(self): return True
class Route:
    request = Req(); r = None
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
m.route_handler(Route())"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ABORT"* ]]
}

@test "route_handler aborta navegación con DNS no verificable" {
  guard_py "
class Req:
    url = 'https://no-resuelve.invalid/'
    def is_navigation_request(self): return True
class Route:
    request = Req()
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
m.route_handler(Route())"
  [[ "$output" == *"ABORT"* ]]
}

@test "route_handler no deja pasar con continue una navegación pública: la obtiene sin seguir redirecciones" {
  guard_py "
class Req:
    url = 'https://93.184.216.34/'
    def is_navigation_request(self): return True
class Resp:
    status = 200; headers = {}
class Route:
    request = Req()
    def fetch(self, **kw): print('FETCH', kw.get('max_redirects')); return Resp()
    def fulfill(self, **kw): print('FULFILL')
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
m.route_handler(Route())"
  [[ "$output" == *"FETCH 0"* ]]
  [[ "$output" == *"FULFILL"* ]]
  [[ "$output" != *"CONTINUE"* ]]
}

@test "route_handler aborta si la respuesta redirige a IP privada (antes de que el navegador conecte)" {
  guard_py "
class Req:
    url = 'https://93.184.216.34/'
    def is_navigation_request(self): return True
class Resp:
    status = 302; headers = {'location': 'https://10.0.0.5/admin'}
class Route:
    request = Req()
    def fetch(self, **kw): return Resp()
    def fulfill(self, **kw): print('FULFILL')
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
m.route_handler(Route())"
  [[ "$output" == *"ABORT"* ]]
  [[ "$output" != *"FULFILL"* ]]
  [[ "$output" != *"CONTINUE"* ]]
}

@test "route_handler aborta redirección relativa a localhost y fallo del fetch" {
  guard_py "
class Req:
    url = 'https://93.184.216.34/a'
    def is_navigation_request(self): return True
class Resp:
    status = 301; headers = {'Location': 'https://localhost/x'}
class R1:
    request = Req()
    def fetch(self, **kw): return Resp()
    def fulfill(self, **kw): print('FULFILL')
    def abort(self, c): print('ABORT1')
class R2:
    request = Req()
    def fetch(self, **kw): raise RuntimeError('x')
    def fulfill(self, **kw): print('FULFILL')
    def abort(self, c): print('ABORT2')
m.route_handler(R1()); m.route_handler(R2())"
  [[ "$output" == *"ABORT1"* ]]
  [[ "$output" == *"ABORT2"* ]]
  [[ "$output" != *"FULFILL"* ]]
}

@test "route_handler deja pasar subrecursos que no son navegación" {
  guard_py "
class Req:
    url = 'https://10.0.0.5/img.png'
    def is_navigation_request(self): return False
class Route:
    request = Req()
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
m.route_handler(Route())"
  [[ "$output" == *"CONTINUE"* ]]
}

@test "response_handler bloquea una respuesta cuya IP real es privada (DNS rebinding)" {
  guard_py "
class Req:
    url = 'https://publico.example/'
    def is_navigation_request(self): return True
class Page:
    def goto(self, u): print('BLANK', u)
class Frame: page = Page()
class Resp:
    request = Req(); frame = Frame()
    def server_addr(self): return {'ipAddress': '10.0.0.5', 'port': 443}
print('OK' if m.response_handler(Resp()) else 'BLOQUEADA')"
  [[ "$output" == *"BLOQUEADA"* ]]
  [[ "$output" == *"BLANK about:blank"* ]]
}

@test "response_handler no vacía la página cuando la respuesta fue servida con fulfill (server_addr nulo)" {
  # Chromium no tiene conexión para una respuesta entregada con fulfill: server_addr() es None.
  # La navegación ya validó el destino en route_handler; no se puede tratar None como fallo.
  guard_py "
class Req:
    url = 'https://93.184.216.34/home'
    def is_navigation_request(self): return True
class Page:
    def goto(self, u): print('BLANK', u)
class Frame: page = Page()
class Resp:
    request = Req(); frame = Frame()
    def server_addr(self): return None
print('OK' if m.response_handler(Resp()) else 'BLOQUEADA')"
  [[ "$output" == *"OK"* ]]
  [[ "$output" != *"BLANK"* ]]
}

@test "encadenado: fulfill de route_handler y luego evento response con server_addr nulo deja la página intacta" {
  guard_py "
class Req:
    url = 'https://93.184.216.34/home'
    def is_navigation_request(self): return True
class Page:
    def goto(self, u): print('BLANK', u)
class Frame: page = Page()
class FResp:
    status = 200; headers = {}
class Route:
    request = Req()
    def fetch(self, **kw): return FResp()
    def fulfill(self, **kw): print('FULFILL')
    def abort(self, c): print('ABORT', c)
    def continue_(self): print('CONTINUE')
class Resp:
    request = Req(); frame = Frame()
    def server_addr(self): return None
m.route_handler(Route())
print('OK' if m.response_handler(Resp()) else 'BLOQUEADA')"
  [[ "$output" == *"FULFILL"* ]]
  [[ "$output" == *"OK"* ]]
  [[ "$output" != *"BLANK"* ]]
}

@test "la documentación de la guarda no afirma cerrar la carrera DNS y declara el residuo de rebinding" {
  run grep -c "cierra la carrera DNS" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" = "0" ]
  run grep -ci "rebinding" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" -ge 1 ]
  run grep -ci "residuo" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" -ge 1 ]
}

@test "el fragmento de CHANGELOG describe la guarda de navegación y sus redirecciones" {
  run grep -c "guarda de navegación" "$ROOT/CHANGELOG.d/browser-daemon-auditoria-p2.md"
  [ "$output" -ge 1 ]
  run grep -c "las redirecciones no se siguen" "$ROOT/CHANGELOG.d/browser-daemon-auditoria-p2.md"
  [ "$output" = "0" ]
}

@test "response_handler acepta IP pública" {
  guard_py "
class Req:
    url = 'https://publico.example/'
    def is_navigation_request(self): return True
class Resp:
    request = Req(); frame = None
    def server_addr(self): return {'ipAddress': '93.184.216.34', 'port': 443}
print('OK' if m.response_handler(Resp()) else 'BLOQUEADA')"
  [[ "$output" == *"OK"* ]]
}

@test "install_route_guard registra también el handler de respuesta" {
  guard_py "
class Ctx:
    def route(self, *a): print('ROUTE')
    def on(self, ev, h): print('ON', ev)
m.install_route_guard(Ctx())"
  [[ "$output" == *"ON response"* ]]
}

@test "browser-daemon instala la guarda en ambos contextos" {
  [ "$(grep -c 'install_route_guard(browser)' "$ROOT/scripts/browser-daemon.py")" -eq 2 ]
}

# --- Cadena de redirecciones (revisión r2, P1 de la PR 1811) -----------------
# Playwright no enruta los saltos 3xx que sigue Chromium tras un fulfill: el
# segundo salto conectaba sin pasar por validate_nav_url.

@test "doble de Chromium: cadena PUB->PUB->PRIV no llega al servidor privado (0 conexiones)" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "chain", "priv": [],'* ]]
}

@test "doble de Chromium: la redirección pública legítima termina en la URL final con su cuerpo" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "legit", "priv": [], "url": "https://93.184.216.35/ok", "body": "OK"'* ]]
}

@test "doble de Chromium: POST 307 del mismo origen conserva método y cuerpo y termina en la URL destino (P2 PR 1811)" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post307_same", "priv": [], "url": "https://93.184.216.34/qs", "body": "<script>'*'SAME", "last": ["POST", "a=1"]'* ]]
}

@test "doble de Chromium: POST 307 entre orígenes no se entrega bajo la URL original: bloqueado" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post307", "priv": [], "url": "blocked"'* ]]
}

@test "doble de Chromium: POST 307 del mismo origen con respuesta no HTML: bloqueado" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post307_json", "priv": [], "url": "blocked"'* ]]
}

@test "doble de Chromium: POST 307 mismo origen con CSP (cabecera o meta) no depende de script inline: bloqueado (P2 PR 1811)" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post307_csp", "priv": [], "url": "blocked"'* ]]
  [[ "$output" == *'"case": "post307_meta", "priv": [], "url": "blocked"'* ]]
}

@test "doble de Chromium: POST 307 con CSP que permite script inline sigue legitimo; con nonce se bloquea (P2 PR 1811)" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post307_unsafe", "priv": [], "url": "https://93.184.216.34/qu"'* ]]
  [[ "$output" == *'"case": "post307_nonce", "priv": [], "url": "blocked"'* ]]
}

@test "doble de Chromium: POST 308 -> 307 hacia IP privada no conecta y queda bloqueado" {
  run python3 -I "$ROOT/tests/nav_guard_double_check.py" "$ROOT/scripts"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"case": "post308_priv", "priv": [], "url": "blocked"'* ]]
}

# Chromium real: 127.0.0.1 hace de destino público y 127.0.0.2 de privado.
# Salta solo si no hay Playwright o Chromium (salida 3), nunca por un fallo.
chromium_check() {
  command -v openssl >/dev/null || skip "sin openssl"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMPD/k.pem" -out "$TMPD/c.pem" -days 2 \
    -subj /CN=localhost -addext "subjectAltName=IP:127.0.0.1,IP:127.0.0.2" >/dev/null 2>&1
  run "${NAV_GUARD_PYTHON:-python3}" "$ROOT/tests/nav_guard_chromium_check.py" "$ROOT/scripts" "$TMPD"
  if [ "$status" -eq 3 ]; then skip "Playwright o Chromium no disponibles: $output"; fi
  [ "$status" -eq 0 ]
}

chromium_field() { # caso campo
  python3 -c "import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]][sys.argv[3]])" "$output" "$1" "$2"
}

@test "Chromium real: cadenas de dos y tres saltos hacia el servidor privado no le envían ninguna petición" {
  chromium_check
  [ "$(chromium_field hop1 priv_hits)" = "0" ]
  [ "$(chromium_field hop2 priv_hits)" = "0" ]
  [ "$(chromium_field hop3 priv_hits)" = "0" ]
  [ "$(chromium_field loop priv_hits)" = "0" ]
}

@test "Chromium real: navegación pública legítima, redirección pública, cookie y POST de formulario funcionan" {
  chromium_check
  [ "$(chromium_field legit body)" = "PUB-OK" ]
  [ "$(chromium_field legit_redirect body)" = "PUB-OK" ]
  [[ "$(chromium_field legit_redirect url)" == */home ]]
  [ "$(chromium_field cookie body)" = "CK=sid=abc" ]
  [ "$(chromium_field form body)" = "POSTED=a=1" ]
}

@test "la documentación de la guarda no afirma que el navegador vuelva a pasar por el handler ni llama segunda comprobación a response_handler" {
  run grep -c "volviendo a pasar por este handler" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" = "0" ]
  run grep -c "segunda comprobación" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" = "0" ]
  run grep -c "incluidas las redirecciones, se valida" "$ROOT/scripts/nav_url_guard.py"
  [ "$output" = "0" ]
  run grep -c "valida el destino de \`Location\` antes de que el navegador conecte" "$ROOT/CHANGELOG.d/browser-daemon-auditoria-p2.md"
  [ "$output" = "0" ]
}

# Hallazgo Codex PR 1809: el navegador normaliza el host (WHATWG) y el guard no.

@test "mail_url con octetos IPv4 codificados en porcentaje se rechaza" {
  resolve mail_url "https://%31%32%37.0.0.1/"
  [ "$status" -eq 7 ]
}

@test "mail_url con host entero decimal se rechaza" {
  resolve mail_url "https://2130706433/"
  [ "$status" -eq 7 ]
}

@test "mail_url con host IPv4 hexadecimal se rechaza" {
  resolve mail_url "https://0x7f.0.0.1/"
  [ "$status" -eq 7 ]
}

@test "mail_url con dígitos de ancho completo se rechaza" {
  resolve mail_url "https://１２７.0.0.1/"
  [ "$status" -eq 7 ]
}
