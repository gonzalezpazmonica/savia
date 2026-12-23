#!/usr/bin/env bats
# SE-462 — resumen del registro de observación de la regla de retransmisión.
# Ref: docs/specs/SE-462-read-is-not-relay.spec.md

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/dome-relay-summary.py"
  TMP="$(mktemp -d)"
  LOG="$TMP/obs.jsonl"
}

teardown() { rm -f "$LOG"; rmdir "$TMP"; }

line() { printf '{"fecha":"%s","destino":"%s","nivel":"N2","autonoma":%s,"sesion":"%s"}\n' "$1" "$2" "$3" "$4" >> "$LOG"; }

@test "sin fichero de registro dice «sin datos», no cero" {
  run python3 "$SCRIPT" --log "$TMP/no-existe"
  [ "$status" -eq 0 ]
  [[ "$output" == "sin datos"* ]]
  [[ "$output" != *": 0"* ]]
}

@test "un registro vacío o solo ilegible dice «sin datos»" {
  : > "$LOG"
  run python3 "$SCRIPT" --log "$LOG"
  [[ "$output" == "sin datos"* ]]
  printf 'basura\n{"destino":1}\n' > "$LOG"
  run python3 "$SCRIPT" --log "$LOG"
  [[ "$output" == "sin datos"* ]]
  [[ "$output" == *"líneas ilegibles: 2"* ]]
}

@test "cuenta casos por clase de destino y sesiones distintas" {
  line 2026-12-23T10:00:00 subida false aaa
  line 2026-12-23T11:00:00 subida true aaa
  line 2026-12-24T09:00:00 PR false bbb
  line 2026-12-25T09:00:00 correo false sin-id
  echo basura >> "$LOG"
  run python3 "$SCRIPT" --log "$LOG"
  [ "$status" -eq 0 ]
  [[ "$output" == *"habría bloqueado: 4"* ]]
  [[ "$output" == *"subida: 2"* ]]
  [[ "$output" == *"PR: 1"* ]]
  [[ "$output" == *"correo: 1"* ]]
  [[ "$output" == *"web: 0"* ]]
  [[ "$output" == *"sesiones distintas: 2"* ]]
  [[ "$output" == *"sin identificador de sesión: 1"* ]]
  [[ "$output" == *"en sesión autónoma: 1"* ]]
  [[ "$output" == *"2026-12-23T10:00:00 a 2026-12-25T09:00:00"* ]]
  [[ "$output" == *"líneas ilegibles: 1"* ]]
}

@test "sin --log lee el registro del HOME" {
  mkdir -p "$TMP/.savia"
  HOME="$TMP" run python3 "$SCRIPT"
  rmdir "$TMP/.savia"
  [[ "$output" == "sin datos"*".savia/dome-relay-observado.jsonl"* ]]
}

# relay-sinks.md es lo que se consulta: no puede dar por activo un control que la rama no trae.
@test "relay-sinks.md avisa de «solo OpenCode» mientras el núcleo de Claude Code no traiga la regla" {
  notice='Hoy esta regla solo actúa en OpenCode'
  doc="$REPO_ROOT/docs/rules/domain/relay-sinks.md"
  if grep -q 'SAVIA_DOME_RELAY' "$REPO_ROOT/.claude/hooks/lib/dome_guard.py"; then
    ! grep -qF "$notice" "$doc"
  else
    head -n 8 "$doc" | grep -qF "$notice"
  fi
}

@test "«sin datos» avisa de que puede ser que la regla no esté activa o que no pudiera anotar" {
  run python3 "$SCRIPT" --log "$TMP/no-existe"
  [[ "$output" == *"no es un cero"* ]]
  [[ "$output" == *"la regla puede no estar activa"* ]]
  [[ "$output" == *"no haber podido anotar"* ]]
}

@test "relay-sinks.md dice que un caso sin identificador de sesión no prueba una lectura" {
  grep -qF '`sin-id` no prueban que la sesión leyera nada' "$REPO_ROOT/docs/rules/domain/relay-sinks.md"
}
