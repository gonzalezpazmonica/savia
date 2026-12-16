#!/usr/bin/env bats
setup() { ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"; }
@test "splitter rechaza cero aun con entrada vacia" {
  run bash -c 'printf "" | timeout 2 python3 "$1/scripts/lib/sentence-splitter.py" --max-chars 0' _ "$ROOT"
  [ "$status" -eq 2 ]
}
@test "wrapper rechaza cero sin bloquearse" {
  run timeout 2 bash "$ROOT/scripts/savia-voice-chunk.sh" --text abc --max-chars 0 --dry-run
  [ "$status" -eq 2 ]
}
@test "splitter conserva separador literal y abreviatura" {
  run bash -c 'printf "%s" "Sr. X ␟ token. Next." | python3 "$1/scripts/lib/sentence-splitter.py"' _ "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'Sr. X ␟ token.\nNext.' ]
}
@test "marcador requerido ausente falla" {
  run bash -c 'source "$1/scripts/lib/placeholder-subst.sh"; placeholder_subst "printf ok" text SAVIA_TTS_TEXT' _ "$ROOT"
  [ "$status" -ne 0 ]
}
@test "marcador presente se sustituye" {
  run bash -c 'source "$1/scripts/lib/placeholder-subst.sh"; placeholder_subst "printf {text}" text SAVIA_TTS_TEXT' _ "$ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 'printf "$SAVIA_TTS_TEXT"' ]
}
@test "chunk rechaza limite negativo y acepta limite uno" {
  run python3 -c 'import importlib.util,sys; s=importlib.util.spec_from_file_location("splitter",sys.argv[1]); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); assert m.chunk("ab",1)==["a","b"]; exec("try:\n m.chunk(\"x\",-1)\nexcept ValueError:\n pass\nelse:\n raise AssertionError()")' "$ROOT/scripts/lib/sentence-splitter.py"
  [ "$status" -eq 0 ]
}
