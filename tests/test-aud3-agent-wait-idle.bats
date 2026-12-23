#!/usr/bin/env bats
# test-aud3-agent-wait-idle.bats — arreglos de la auditoría externa de agent-wait-idle.sh
# Todo en un directorio temporal; los procesos de prueba se limpian en teardown.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/agent-wait-idle.sh"
  T="$(mktemp -d)"
  PIDS=""
}

teardown() {
  for p in $PIDS; do kill "$p" 2>/dev/null || true; done
  wait 2>/dev/null || true
  rm -rf "$T"
}

# ── P2 bloqueante: log enlazado ─────────────────────────────────────────────

@test "P2: log dado como enlace simbólico no se declara idle mientras el destino cambia" {
  : > "$T/real.log"
  ln -s "$T/real.log" "$T/enlace.log"
  sleep 60 &
  AGENT=$!; PIDS="$AGENT"
  # otro proceso escribe en el fichero real a través del enlace; el agente vigilado no escribe en pipes
  bash -c 'while :; do date +%s%N >> "$1"; sleep 0.3; done' _ "$T/real.log" > /dev/null 2>&1 &
  WRITER=$!; PIDS="$PIDS $WRITER"
  run bash "$SCRIPT" --pid "$AGENT" --log "$T/enlace.log" --timeout 6 --poll-interval 1 --idle-threshold 3
  [ "$status" -eq 1 ]
}

@test "regresión: log real sin escrituras se declara idle" {
  : > "$T/real.log"
  sleep 60 &
  AGENT=$!; PIDS="$AGENT"
  run bash "$SCRIPT" --pid "$AGENT" --log "$T/real.log" --timeout 15 --poll-interval 1 --idle-threshold 2
  [ "$status" -eq 0 ]
}

# ── P2 bloqueante: escritura por tubería ────────────────────────────────────

@test "P2: proceso que escribe por una tubería no se declara idle" {
  bash -c 'while :; do echo x; sleep 0.3; done' > >(cat > /dev/null) &
  WRITER=$!; PIDS="$WRITER"
  run bash "$SCRIPT" --pid "$WRITER" --timeout 6 --poll-interval 1 --idle-threshold 3
  [ "$status" -eq 1 ]
}

@test "regresión: proceso quieto con tubería abierta se declara idle" {
  sleep 60 | cat > /dev/null &
  PIDS="$(pgrep -n -x sleep)"
  run bash "$SCRIPT" --pid "$PIDS" --timeout 15 --poll-interval 1 --idle-threshold 2
  [ "$status" -eq 0 ]
}

# ── P2 bloqueante: muestras no observables ──────────────────────────────────

@test "P2: sin contadores de E/S legibles el resultado es indeterminado, no idle" {
  sleep 60 &
  AGENT=$!; PIDS="$AGENT"
  mkdir -p "$T/proc/$AGENT/fdinfo"
  printf 'pos:\t0\nflags:\t02\n' > "$T/proc/$AGENT/fdinfo/0"   # sin fichero io
  export AGENT_WAIT_IDLE_PROC_ROOT="$T/proc"
  run bash "$SCRIPT" --pid "$AGENT" --timeout 5 --poll-interval 1 --idle-threshold 2
  [ "$status" -eq 1 ]
}

# ── P2: validación de intervalos ────────────────────────────────────────────

@test "P2: --poll-interval no numérico se rechaza con exit 3" {
  run bash "$SCRIPT" --pid $$ --poll-interval abc
  [ "$status" -eq 3 ]
}

@test "P2: --poll-interval 0 se rechaza con exit 3" {
  run bash "$SCRIPT" --pid $$ --poll-interval 0
  [ "$status" -eq 3 ]
}

@test "P2: --timeout 0 se rechaza con exit 3" {
  run bash "$SCRIPT" --pid $$ --timeout 0 --dry-run
  [ "$status" -eq 3 ]
}

@test "P2: --timeout no numérico se rechaza con exit 3" {
  run bash "$SCRIPT" --pid $$ --timeout 'a[$(touch '"$T"'/pwn)]'
  [ "$status" -eq 3 ]
  [ ! -e "$T/pwn" ]
}

@test "P2: --idle-threshold negativo se rechaza con exit 3" {
  run bash "$SCRIPT" --pid $$ --idle-threshold -1
  [ "$status" -eq 3 ]
}

@test "P2: la pausa de sondeo no supera el tiempo restante del límite global" {
  sleep 60 &
  AGENT=$!; PIDS="$AGENT"
  start=$(date +%s)
  run bash "$SCRIPT" --pid "$AGENT" --timeout 3 --poll-interval 30 --idle-threshold 60
  end=$(date +%s)
  [ "$status" -eq 1 ]
  [ $(( end - start )) -le 6 ]
}
