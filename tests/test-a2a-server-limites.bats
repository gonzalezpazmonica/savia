#!/usr/bin/env bats
# Límites de lectura de scripts/a2a-server.py (auditoría de Codex, P2).
# Solo 127.0.0.1 y puerto libre elegido por el sistema.
# Ref: docs/specs/SE-263-federacion.spec.md

setup() {
  set -uo pipefail
  cd "$BATS_TEST_DIRNAME/.."
  SCRIPT="scripts/a2a-server.py"
  SERVER="$SCRIPT"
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
@test "cuerpo justo en el tope (boundary): se atiende" { probe cl-exact-limit; }
@test "Content-Length ausente: 411 decidido sin esperar al cuerpo" { probe cl-absent; }
@test "Content-Length repetido: 400 decidido sin esperar al cuerpo" { probe cl-repeated; }
@test "Content-Length negativo: 400 decidido sin esperar al cuerpo" { probe cl-negative; }
@test "Content-Length no numérico: 400 decidido sin esperar al cuerpo" { probe cl-text; }
@test "Content-Length vacío: 400" { probe cl-empty; }
@test "Content-Length con signo más: 400" { probe cl-plus; }
@test "Content-Length con dígito no ASCII: 400" { probe cl-superscript; }
@test "Content-Length por encima del tope: 413 decidido sin esperar al cuerpo" { probe cl-over-limit; }
@test "cuerpo large ya enviado: el cliente recibe el 413 (reject)" { probe cl-over-limit-sent; }
@test "rechazado y mudo: no bloquea a la siguiente conexión" { probe mute-after-413; }
@test "rechazado y a gotas: el plazo suelta la conexión (timeout)" { probe slow-after-413; }
@test "Content-Length de miles de cifras: 413" { probe cl-huge; }
@test "cuerpo a gotas: no bloquea a la siguiente conexión" { probe slow-body; }
@test "cabeceras a gotas: no bloquean a la siguiente conexión" { probe slow-headers; }
@test "conexión muda: no bloquea a la siguiente conexión" { probe slow-idle; }
@test "cuerpo incompleto al vencer el plazo: 408 sin procesar" { probe slow-status; }

@test "cuerpo incompleto con la escritura cerrada: 400 (invalid body)" { probe short-body; }
@test "chunked sin Content-Length (missing): 411" { probe cl-chunked; }
@test "cabeceras sin terminar al vencer el plazo (timeout): 408" { probe slow-headers-status; }

@test "el timeout del socket vence antes que el plazo total: aun así 408" { probe socket-timeout-first; }
@test "el plazo vence antes de la primera lectura (boundary): 408" { probe deadline-before-read; }

@test "la sonda de arranque falla con un servidor que no arranca" {
  printf 'raise SystemExit(3)\n' > "$BATS_TEST_TMPDIR/roto.py"
  run timeout 20 python3 "$PROBE" "$BATS_TEST_TMPDIR/roto.py" normal
  [ "$status" -ne 0 ]
  [[ "$output" == *"no arranca"* ]]
}

@test "A2A_READ_TIMEOUT inválido: el servidor no arranca" {
  local v
  for v in 0 -1 abc nan inf 3601 ""; do
    A2A_READ_TIMEOUT="$v" run timeout 5 python3 "$SERVER" --port 0
    echo "$v -> $status $output"
    [ "$status" -eq 1 ]
    [[ "$output" == *"A2A_READ_TIMEOUT"* ]]
  done
}
