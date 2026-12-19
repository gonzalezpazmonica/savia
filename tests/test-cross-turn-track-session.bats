#!/usr/bin/env bats
# tests/test-cross-turn-track-session.bats — barrido Python 2026-11-27.
# scripts/cross-turn-correlation/track.py: --session es un identificador, nunca una ruta.

# track.py acota sus escrituras a <workspace>/output (aud7): el test corre una copia
# del script dentro de un workspace falso para que la raíz de confianza sea la copia.
SRC="${BATS_TEST_DIRNAME}/../scripts/cross-turn-correlation"

setup() {
  export WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/scripts/cross-turn-correlation" "$WS/output"
  cp "$SRC/track.py" "$SRC/sensitive-taxonomy.json" "$WS/scripts/cross-turn-correlation/"
  TRACK="$WS/scripts/cross-turn-correlation/track.py"
  unset CLAUDE_PROJECT_DIR
  export SAVIA_HARDENING_LOG="$WS/output/telemetry.jsonl"
}

@test "session con ../ se rechaza y no escribe fuera de output/cross-turn" {
  run python3 "$TRACK" --session "../../../escapado" --turn t1 --text "hola"
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/escapado.jsonl" ]
}

@test "session absoluta se rechaza" {
  run python3 "$TRACK" --session "$BATS_TEST_TMPDIR/abs" --turn t1 --text "hola"
  [ "$status" -ne 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/abs.jsonl" ]
}

@test "session válida sigue registrando el turno" {
  run python3 "$TRACK" --session "abc-123_X" --turn t1 --text "hola"
  [ "$status" -eq 0 ]
  [ -f "$WS/output/cross-turn/abc-123_X.jsonl" ]
}

# ── Casi equivalente de la auditoría de mutación 2b (B12) ────────────────────
# main valida --session con argparse: exit 2 y mensaje, no una traza ValueError.
# Ref: docs/evidence/mutacion/20261129-barridos-b-supervivientes.md
@test "session inválida (B12): exit 2 de argparse con 'invalid --session', sin traza" {
  run python3 "$TRACK" --session "../x" --turn t1 --text "hola"
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid --session"* ]]
  [[ "$output" != *"Traceback"* ]]
}
