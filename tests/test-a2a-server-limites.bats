#!/usr/bin/env bats
# Límites de lectura de scripts/a2a-server.py (auditoría de Codex, P2).
# Solo 127.0.0.1 y puerto libre elegido por el sistema.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  SERVER="scripts/a2a-server.py"
  PROBE="tests/fixtures/a2a_probe.py"
}

teardown() {
  cd /
}

probe() {
  run timeout 20 python3 "$PROBE" "$SERVER" "$1"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "petición normal: misma respuesta" { probe normal; }
@test "cuerpo justo en el tope: se atiende" { probe cl-exact-limit; }
@test "Content-Length ausente: 411 sin leer el cuerpo" { probe cl-absent; }
@test "Content-Length repetido: 400 sin leer el cuerpo" { probe cl-repeated; }
@test "Content-Length negativo: 400 sin leer el cuerpo" { probe cl-negative; }
@test "Content-Length no numérico: 400 sin leer el cuerpo" { probe cl-text; }
@test "Content-Length vacío: 400" { probe cl-empty; }
@test "Content-Length con signo más: 400" { probe cl-plus; }
@test "Content-Length con dígito no ASCII: 400" { probe cl-superscript; }
@test "Content-Length por encima del tope: 413 sin leer el cuerpo" { probe cl-over-limit; }
@test "Content-Length de miles de cifras: 413" { probe cl-huge; }
@test "cuerpo a gotas: no bloquea a la siguiente conexión" { probe slow-body; }
@test "cabeceras a gotas: no bloquean a la siguiente conexión" { probe slow-headers; }
@test "conexión muda: no bloquea a la siguiente conexión" { probe slow-idle; }
@test "cuerpo incompleto al vencer el plazo: 408 sin procesar" { probe slow-status; }

@test "la sonda de arranque falla con un servidor que no arranca" {
  printf 'raise SystemExit(3)\n' > "$BATS_TEST_TMPDIR/roto.py"
  run timeout 20 python3 "$PROBE" "$BATS_TEST_TMPDIR/roto.py" normal
  [ "$status" -ne 0 ]
  [[ "$output" == *"no arranca"* ]]
}

@test "A2A_READ_TIMEOUT inválido: el servidor no arranca" {
  local v
  for v in 0 -1 abc nan inf; do
    A2A_READ_TIMEOUT="$v" run timeout 5 python3 "$SERVER" --port 0
    echo "$v -> $status $output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"A2A_READ_TIMEOUT"* ]]
  done
}
