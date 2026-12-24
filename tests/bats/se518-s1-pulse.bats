#!/usr/bin/env bats
# SE-518 S1 — Pulse: contratos con esquema y validador, lanzador, `pulse status` y canal de respaldo.
# Ref: SE-518 S1 (AC-3, AC-12 parcial, AC-17; AC-18 solo el lado Pulse). AC-1 y AC-2 dependen de Soul: no se verifican aquí.
# La batería completa vive en projects/pulse/tests/test_pulse.py (stdlib); aquí se ejecuta y se
# comprueba la CLI de extremo a extremo con un estado temporal fuera del repo.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
PULSE="$REPO_ROOT/projects/pulse/bin/pulse"

setup() {
  export PULSE_DATA_DIR="$BATS_TEST_TMPDIR/datos/pulse"
  export PULSE_EFECTOS_REGISTRO="$BATS_TEST_TMPDIR/sin-registro.jsonl"
}

@test "batería unittest de Pulse S1 en verde" {
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_pulse.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "lectura del registro: una vez por orden y sin perder el fallo cerrado" {
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_lectura.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "SE-518 S5: métricas de ejecuciones desde el ledger (AC-26, AC-27)" {
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_metricas.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "sin latido, status dice sin señales y nunca todo bien" {
  run "$PULSE" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Pulse: sin señales"* ]]
  [[ "$output" != *"da señales"* ]]
}

@test "el lanzador propaga el código y deja inicio y fin con clase" {
  run "$PULSE" run --job-id w1 -- sh -c 'exit 3'
  [ "$status" -eq 3 ]
  run grep -c '"tipo": "job_finished"' "$PULSE_DATA_DIR/eventos.jsonl"
  [ "$output" = "1" ]
  run grep '"rc": 3' "$PULSE_DATA_DIR/eventos.jsonl"
  [[ "$output" == *'"clase": "desconocida"'* ]]
}

@test "un fin genera la petición con las cinco cosas y la lista el inbox" {
  run "$PULSE" run --job-id w1 -- true
  [ "$status" -eq 0 ]
  run "$PULSE" inbox
  [[ "$output" == *"Por qué ahora"* && "$output" == *"Si no contestas"* && "$output" == *"Si aplazas"* && "$output" == *"Vale hasta"* ]]
}

@test "negativo: entrada inválida sale con 2 y no escribe nada" {
  run "$PULSE" run --job-id 'a;b' -- true
  [ "$status" -eq 2 ]
  [ ! -e "$PULSE_DATA_DIR/eventos.jsonl" ]
}

@test "negativo: con Soul presente el respaldo no emite" {
  "$PULSE" run --job-id w1 -- true
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  later=$(date -u -d '+2 minutes' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v+2M +%Y-%m-%dT%H:%M:%SZ)
  printf '{"schema_version":"1","at":"%s","valid_until":"%s"}' "$now" "$later" > "$PULSE_DATA_DIR/presencia.json"
  chmod 600 "$PULSE_DATA_DIR/presencia.json"
  run "$PULSE" deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *"Soul presente: no emito nada"* ]]
  run grep -c aviso_respaldo "$PULSE_DATA_DIR/eventos.jsonl"
  [ "$output" = "0" ]
}

@test "sin Soul el respaldo avisa una vez y no repite" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"        # notificador falso: nunca avisa de verdad en el escritorio
  printf '#!/bin/sh\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/notify-send"
  chmod +x "$BATS_TEST_TMPDIR/bin/notify-send"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  "$PULSE" run --job-id w1 -- true
  run "$PULSE" deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *"Avisos por respaldo: 1"* ]]
  run "$PULSE" deliver
  [ "$status" -eq 0 ]
  [[ "$output" == *"Avisos por respaldo: 0"* ]]
}

@test "negativo: con el ledger inseguro el respaldo no avisa y sale con 1" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\ntouch "%s"\n' "$BATS_TEST_TMPDIR/notificado" > "$BATS_TEST_TMPDIR/bin/notify-send"
  chmod +x "$BATS_TEST_TMPDIR/bin/notify-send"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  "$PULSE" run --job-id w1 -- true
  chmod 666 "$PULSE_DATA_DIR/eventos.jsonl"
  run "$PULSE" deliver
  [ "$status" -eq 1 ]
  [[ "$output" == *"ledger"* ]]
  [ ! -e "$BATS_TEST_TMPDIR/notificado" ]
}

@test "SE-518 A1 S1n: batería de la revisión diaria de la comprobación nocturna en verde" {
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_nocturna.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
  # Incluye la escritura corta en el ledger (SE-559 H1): sin esta línea CI no la ejecuta.
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_nocturna_aud3.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
  # Todas las definidas: una clase escrita después de unittest.main() no llega a ejecutarse.
  local definidas
  definidas="$(grep -c '^    def test_' "$REPO_ROOT/projects/pulse/tests/test_nocturna_aud3.py")"
  [[ "$output" == *"Ran $definidas tests"* ]]
  # Y una PR que solo cambie el ledger (store.py) tiene que elegir esta suite en el selector de CI.
  local fix="$BATS_TEST_TMPDIR/sel" cambiado="projects/pulse/pulse/store.py" base
  (cd "$REPO_ROOT" && bash scripts/ci-bats-deps.sh --generate >/dev/null)
  mkdir -p "$fix/tests/bats" "$fix/$(dirname "$cambiado")"
  cp "$REPO_ROOT/tests/bats/.deps.json" "$fix/tests/bats/.deps.json"
  git -C "$fix" init -q
  git -C "$fix" -c user.email=t@t -c user.name=t add -A
  git -C "$fix" -c user.email=t@t -c user.name=t commit -q -m base
  base="$(git -C "$fix" rev-parse HEAD)"
  echo "# cambio" > "$fix/$cambiado"
  git -C "$fix" add -A
  git -C "$fix" -c user.email=t@t -c user.name=t commit -q -m cambio
  run env SAVIA_BATS_FULL_THRESHOLD_PCT=50 bash -c 'cd "$1" && bash "$2" --base "$3"' _ \
    "$fix" "$REPO_ROOT/scripts/ci-select-bats.sh" "$base"
  [ "$status" -eq 0 ]
  [[ " $output " == *" se518-s1-pulse.bats "* ]]
  [[ " $output " == *" se532-s3-catalogo-deriva.bats "* ]]
}

@test "SE-518 A1 S1n negativo: sin configuración nocturna sale con 1 y no consulta" {
  run env -u PULSE_NOCTURNA_REPO -u PULSE_NOCTURNA_FLUJO "$PULSE" nocturna
  [ "$status" -eq 1 ]
  [[ "$output" == *"no consulto nada"* ]]
  run "$PULSE" status
  [[ "$output" == *"Comprobación nocturna: sin configurar"* ]]
}
