#!/usr/bin/env bats
# aud14 render-placeholder: marcador requerido ausente debe fallar (P2).
setup() { LIB="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)/scripts/lib/placeholder-subst.sh"; }

@test "marcador requerido ausente devuelve error" {
  run bash -c "source '$LIB'; placeholder_subst 'printf ok' text SAVIA_TTS_TEXT required"
  [ "$status" -ne 0 ]
  [[ "$output" == *"text"* ]]
}

@test "marcador requerido presente sustituye" {
  run bash -c "source '$LIB'; placeholder_subst 'echo {text}' text V required"
  [ "$status" -eq 0 ]
  [ "$output" = 'echo "$V"' ]
}

@test "sin required el comportamiento previo se mantiene" {
  run bash -c "source '$LIB'; placeholder_subst 'printf ok' text V"
  [ "$status" -eq 0 ]
  [ "$output" = 'printf ok' ]
}

@test "voice-chunk: SAVIA_TTS_CMD sin {out} falla" {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  SAVIA_TTS_CMD='true {text}' run bash "$ROOT/scripts/savia-voice-chunk.sh" --text "Hola." --out "$BATS_TEST_TMPDIR/x.wav"
  [ "$status" -ne 0 ]
}
