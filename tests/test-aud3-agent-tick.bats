#!/usr/bin/env bats
# test-aud3-agent-tick.bats — arreglos de la auditoría externa de agent-tick.sh

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/agent-tick.sh"
  T="$(mktemp -d)"
  export AGENT_TICK_STATE="$T/estado/tick.json"
  export AGENT_HEAVY_TICK_INTERVAL=300
}

teardown() { chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"; }

@test "P2: light no comunica éxito si no puede persistir el estado" {
  mkdir -p "$T/estado"
  mkdir "$T/estado/tick.json"      # un directorio impide escribir el fichero de estado
  run bash "$SCRIPT" --mode light
  [ "$status" -ne 0 ]
  [[ "$output" != *"TICK_MODE=light"* ]]
}

@test "P2: heavy no comunica éxito si no puede persistir el estado" {
  mkdir -p "$T/estado"
  mkdir "$T/estado/tick.json"
  run bash "$SCRIPT" --mode heavy
  [ "$status" -ne 0 ]
  [[ "$output" != *"TICK_MODE=heavy"* ]]
}

@test "P2: directorio de estado imposible de crear da error" {
  : > "$T/ocupado"                 # un fichero donde debería ir el directorio
  export AGENT_TICK_STATE="$T/ocupado/sub/tick.json"
  run bash "$SCRIPT" --mode heavy
  [ "$status" -ne 0 ]
}

@test "P2: ejecuciones simultáneas autorizan un solo tick pesado" {
  for i in 1 2 3 4 5 6 7 8; do
    bash "$SCRIPT" --mode heavy > "$T/out.$i" 2>&1 &
  done
  wait
  n=$(grep -l '^TICK_MODE=heavy' "$T"/out.* | wc -l)
  [ "$n" -eq 1 ]
}

@test "regresión: segundo heavy dentro del intervalo se salta" {
  bash "$SCRIPT" --mode heavy >/dev/null
  run bash "$SCRIPT" --mode heavy
  [ "$status" -eq 0 ]
  [[ "$output" == *"TICK_SKIPPED=true"* ]]
}

@test "regresión: light y status siguen funcionando" {
  run bash "$SCRIPT" --mode light
  [ "$status" -eq 0 ]
  [[ "$output" == *"TICK_MODE=light"* ]]
  run bash "$SCRIPT" --status
  [[ "$output" == *"TICK_MODE=light"* ]]
}
