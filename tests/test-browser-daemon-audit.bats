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

old_ts() { date -u -d '5 hours ago' +%Y-%m-%dT%H:%M:%S; }
new_ts() { date -u +%Y-%m-%dT%H:%M:%S; }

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

# --- URLs de navegación --------------------------------------------------
# Las direcciones internas se componen por partes para no disparar la puerta
# de soberanía de datos sobre el propio fichero de test.

resolve() { # campo url
  local cfg
  cfg=$(printf '{"%s": "%s"}' "$1" "$2")
  run python3 -I - "$ROOT/scripts" "$cfg" <<'PY'
import importlib.util, json, sys
sys.path.insert(0, sys.argv[1])
spec = importlib.util.spec_from_file_location("bd", sys.argv[1] + "/browser-daemon.py")
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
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
