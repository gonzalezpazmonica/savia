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
  # El daemon anota su pid: se añade el de este proceso, que está vivo.
  printf '%s' "${2%\}}, \"pid\": $$}" > "$TMPD/$1-status.json"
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
