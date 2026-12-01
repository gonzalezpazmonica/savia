#!/usr/bin/env bats
# Auditoría de mutación de #1647 (1e22d1fc4): registro local de bloqueos de guardas (SE-510 D2/AC-4),
# lado Python y bash: scripts/guard_blocks.py y scripts/guard-blocks.sh.
# Cada test mata un superviviente de la suite de la PR (tests/test-se510-s2-guard-fixes.bats).
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md (AC-4),
#      docs/evidence/mutacion/pr1647-se510-bloqueos.md (tabla de mutantes).

setup() {
  set -o pipefail
  cd "$BATS_TEST_DIRNAME/.."
  TMP="$BATS_TEST_TMPDIR"
  export SAVIA_GUARD_BLOCKS_LOG="$TMP/blocks.jsonl" SAVIA_GUARD_BLOCKS_KEY="$TMP/key"
  unset SAVIA_GUARD_LOG_INPUT SAVIA_GUARD_BLOCK_REASON
}

field() {  # field <expresión python sobre la última fila r>
  python3 -c 'import json,os,sys; r=[json.loads(l) for l in open(os.environ["SAVIA_GUARD_BLOCKS_LOG"]) if l.strip()][-1]; print(eval(sys.argv[1]))' "$1"
}

redact() { python3 -c 'import sys; sys.path.insert(0, "scripts"); from guard_blocks import redact; print(redact(sys.argv[1]))' "$1"; }

@test "P01 seguridad: clave legible por el grupo (0640) → cmd_hmac vacío" {
  printf '%064d' 0 >"$SAVIA_GUARD_BLOCKS_KEY" && chmod 640 "$SAVIA_GUARD_BLOCKS_KEY"
  run bash -c "echo 'git push --force' | bash scripts/guard-blocks.sh record --guard p --reason r"
  [ "$status" -eq 0 ]
  [ "$(field 'repr(r["cmd_hmac"]) + " " + r["hmac"]')" = "'' no-key" ]
}

@test "P03 límite: clave de 31 caracteres no firma; la de 32 sí" {
  printf '%031d' 0 >"$SAVIA_GUARD_BLOCKS_KEY" && chmod 600 "$SAVIA_GUARD_BLOCKS_KEY"
  echo x | bash scripts/guard-blocks.sh record --guard p --reason r >/dev/null
  [ "$(field 'r["hmac"]')" = "no-key" ]
  printf '%032d' 0 >"$SAVIA_GUARD_BLOCKS_KEY"
  echo x | bash scripts/guard-blocks.sh record --guard p --reason r >/dev/null
  [ "$(field 'r["hmac"] + " " + str(len(r["cmd_hmac"]))')" = "ok 64" ]
}

@test "P04: la redacción conserva la clave y tapa solo el valor" {
  [ "$(redact 'export PASSWORD=hunter2 && ls')" = "export PASSWORD=[REDACTED] && ls" ]
  [ "$(redact 'mysql -u root --password secreto db')" = "mysql -u root --password [REDACTED] db" ]
}

@test "P05 límite: un token de 32 caracteres se tapa; uno de 31 no" {
  t32=$(printf 'A1b2C3d4%.0s' 1 2 3 4)
  [ "$(redact "echo $t32")" = "echo [REDACTED]" ]
  [ "$(redact "echo ${t32:0:31}")" = "echo ${t32:0:31}" ]
}

@test "P07: el HMAC es de la orden, venga en JSON del hook o en texto" {
  printf '%064d' 7 >"$SAVIA_GUARD_BLOCKS_KEY" && chmod 600 "$SAVIA_GUARD_BLOCKS_KEY"
  printf '%s' '{"tool_input":{"command":"ls -la"}}' | SAVIA_GUARD_LOG_INPUT=1 \
    bash scripts/guard-blocks.sh record --guard p --reason r >/dev/null
  a=$(field 'r["cmd_hmac"]')
  [ "$(field 'r["input"]')" = "ls -la" ]
  printf '%s' 'ls -la' | bash scripts/guard-blocks.sh record --guard p --reason r >/dev/null
  [ "$(field 'r["cmd_hmac"]')" = "$a" ]
}

@test "P11 fallo cerrado: un log que no es un fichero normal de esta persona no se escribe" {
  SAVIA_GUARD_BLOCKS_LOG=/dev/null run python3 scripts/guard_blocks.py record --guard g --reason x </dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"no es un fichero de esta persona"* ]]
}

@test "P12: --since filtra hacia delante, no hacia atrás" {
  echo x | bash scripts/guard-blocks.sh record --guard g --reason r >/dev/null
  run bash scripts/guard-blocks.sh report --json --since 2000-01-01
  [ "$(printf '%s' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["total"]["blocks"])')" = "1" ]
  run bash scripts/guard-blocks.sh report --json --since 2999-01-01
  [ "$(printf '%s' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["total"]["blocks"])')" = "0" ]
}

@test "P13: la tasa FP cuenta los falsos positivos, no los verdaderos" {
  a=$(echo x | bash scripts/guard-blocks.sh record --guard g --reason r)
  bash scripts/guard-blocks.sh mark "$a" false-positive >/dev/null
  run bash scripts/guard-blocks.sh report --json
  [ "$(printf '%s' "$output" | python3 -c 'import json,sys; g=json.load(sys.stdin)["guards"]["g"]; print(g["fp"], g["fp_rate"])')" = "1 100.0%" ]
  b=$(echo y | bash scripts/guard-blocks.sh record --guard h --reason r)
  bash scripts/guard-blocks.sh mark "$b" true-positive >/dev/null
  run bash scripts/guard-blocks.sh report --json
  [ "$(printf '%s' "$output" | python3 -c 'import json,sys; g=json.load(sys.stdin)["guards"]["h"]; print(g["fp"], g["fp_rate"])')" = "0 0.0%" ]
}

@test "P14 ancla: un id con más de 12 hex es de uso incorrecto (2), no «no existe» (1)" {
  a=$(echo x | bash scripts/guard-blocks.sh record --guard g --reason r)
  run bash scripts/guard-blocks.sh mark "${a}0" false-positive
  [ "$status" -eq 2 ]
}

@test "S04: el motivo es la primera línea no vacía del hook" {
  printf '#!/usr/bin/env bash\ncat >/dev/null\necho >&2\necho "BLOQUEADO [x]: motivo real" >&2\nexit 2\n' >"$TMP/hb.sh"
  run bash -c "echo '{}' | bash scripts/guard-blocks.sh wrap --guard p -- bash '$TMP/hb.sh'"
  [ "$status" -eq 2 ]
  [ "$(field 'r["reason"]')" = "BLOQUEADO [x]: motivo real" ]
}

@test "S05 fallo cerrado: sin fichero temporal, wrap sale 2 y no ejecuta el hook" {
  printf '#!/usr/bin/env bash\ntouch "%s/ejecutado"\nexit 0\n' "$TMP" >"$TMP/allow.sh"
  run bash -c "echo '{}' | TMPDIR='$TMP/no-existe' bash scripts/guard-blocks.sh wrap --guard g -- bash '$TMP/allow.sh'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"sin fichero temporal"* ]]
  [ ! -e "$TMP/ejecutado" ]
}
