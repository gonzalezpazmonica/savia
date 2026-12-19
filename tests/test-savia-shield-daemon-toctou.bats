#!/usr/bin/env bats
# PR #1672, revisión de seguridad:
#  P2-2 TOCTOU entre realpath y open en la lectura cross-write: quien escriba
#       en el workspace puede cambiar un enlace entre la comprobación y la
#       apertura y recuperar el oráculo de un bit sobre ficheros externos.
#       Se simula el cambio sustituyendo _workspace_path por una ruta que, al
#       abrir, ya es (o atraviesa) un enlace hacia fuera.
#  P2-3 un ~/.savia/shield-token previo legible por otros se aceptaba tal cual.
# Target: scripts/savia-shield-daemon.py

setup() {
  set -uo pipefail
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  DAEMON="$REPO/scripts/savia-shield-daemon.py"
  BASE="$(mktemp -d "${BATS_TMPDIR:-/tmp}/sdt-XXXXXX")"
  WS="$BASE/ws"
  OUT_DIR="$BASE/fuera"
  mkdir -p "$WS/docs" "$OUT_DIR"
  # Credencial partida, construida por trozos para no disparar el propio gate.
  HALF_DISK="Serv""er=db01;"
  export HALF_WRITE="Pass""word=hunter2zz"
  printf '%s' "$HALF_DISK" > "$OUT_DIR/secreto.txt"
  printf '%s' "$HALF_DISK" > "$WS/docs/config.txt"
  ln -s "$OUT_DIR/secreto.txt" "$WS/docs/enlace.txt"
  ln -s "$OUT_DIR" "$WS/dirlink"
  export FAKE_HOME="$BASE/home"
  mkdir -p "$FAKE_HOME"
}

teardown() {
  rm -rf "$BASE" 2>/dev/null || true
}

last_line() { printf '%s' "${lines[${#lines[@]}-1]}"; }

# gate_swapped <ruta que devuelve _workspace_path> → veredicto de gate()
# Simula que la ruta pasó la comprobación y se cambió antes del open().
gate_swapped() {
  ( cd / && CLAUDE_PROJECT_DIR="$WS" HOME="$FAKE_HOME" python3 -I -c '
import importlib.util, sys
spec = importlib.util.spec_from_file_location("ssd", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m._workspace_path = lambda fp: sys.argv[2]
r = m.gate({"tool_input": {"file_path": "docs/x.txt", "content": sys.argv[3]}})
print(r["verdict"])
' "$DAEMON" "$1" "$HALF_WRITE" )
}

@test "control: fichero regular dentro del workspace sigue leyéndose (BLOCK)" {
  run gate_swapped "$WS/docs/config.txt"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "BLOCK" ]
}

@test "P2-2: el último componente pasa a ser un enlace hacia fuera tras la comprobación: no se lee" {
  run gate_swapped "$WS/docs/enlace.txt"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "ALLOW" ]
}

@test "P2-2: un directorio intermedio pasa a ser un enlace hacia fuera: no se lee" {
  run gate_swapped "$WS/dirlink/secreto.txt"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "ALLOW" ]
}

@test "P2-3: un token previo con 0644 queda en 0600 y se avisa" {
  mkdir -p "$FAKE_HOME/.savia"
  printf 'tok-123\n' > "$FAKE_HOME/.savia/shield-token"
  chmod 0644 "$FAKE_HOME/.savia/shield-token"
  run env HOME="$FAKE_HOME" python3 -I -c '
import importlib.util, os, stat, sys
spec = importlib.util.spec_from_file_location("ssd", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
ok = m.load_token()
tp = os.path.join(os.environ["HOME"], ".savia", "shield-token")
print(ok, m.TOKEN, oct(stat.S_IMODE(os.stat(tp).st_mode)))
' "$DAEMON"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "True tok-123 0o600" ]
  [[ "$output" == *"permisos"* ]]
}

@test "P2-3: un token previo con 0600 no se toca ni se avisa" {
  mkdir -p "$FAKE_HOME/.savia"
  printf 'tok-123\n' > "$FAKE_HOME/.savia/shield-token"
  chmod 0600 "$FAKE_HOME/.savia/shield-token"
  run env HOME="$FAKE_HOME" python3 -I -c '
import importlib.util, os, stat, sys
spec = importlib.util.spec_from_file_location("ssd", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
ok = m.load_token()
tp = os.path.join(os.environ["HOME"], ".savia", "shield-token")
print(ok, oct(stat.S_IMODE(os.stat(tp).st_mode)))
' "$DAEMON"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "True 0o600" ]
  [[ "$output" != *"permisos"* ]]
}
