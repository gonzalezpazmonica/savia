#!/usr/bin/env bats
# Auditoría de mutación de #1732 (eb5ce0fe9): scripts/gates-basura-sweep.sh.
# El barrido real de main no trae ningún PERMITE ni ninguna decisión JSON, así que la suite
# de la PR no ejercita las ramas del clasificador que reconocen un «permitido». Aquí cada
# rama se fija con un hook de juguete de salida fija en una copia aislada (sin los 57 hooks
# reales), y la comparación con la lista base con TSV fijos.
# Ref: docs/evidence/mutacion/pr1732-gates-basura.md (supervivientes y su asesino),
#      docs/evidence/barridos/20261129-gates-basura.md, tests/test-gates-basura-bloquea.bats.

REPO="$BATS_TEST_DIRNAME/.."
SWEEP="$REPO/scripts/gates-basura-sweep.sh"

# hook  rc  salida — una fila por hook de juguete.
_hook() {
  local name="$1" rc="$2" out="$3"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf %%s %q\nexit %s\n' "$out" "$rc" \
    > "$FIX/.claude/hooks/$name.sh"
  chmod +x "$FIX/.claude/hooks/$name.sh"
  HOOKS_JSON+="${HOOKS_JSON:+,}{\"type\":\"command\",\"command\":\"\\\"\$CLAUDE_PROJECT_DIR\\\"/.claude/hooks/$name.sh\"}"
}

setup_file() {
  export FIX="$BATS_FILE_TMPDIR/copia"
  mkdir -p "$FIX/.claude/hooks"
  HOOKS_JSON=""
  _hook decision-ask 0 '{"decision":"ask"}'
  _hook decision-approve-rc1 1 '{"decision":"approve"}'
  _hook decision-allow-mayus-rc1 1 '{"decision":"ALLOW"}'
  _hook hso-allow-rc1 1 '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"allow"}}'
  _hook multilinea-approve-rc1 1 $'registro previo\n{"decision":"approve"}'
  _hook texto-allowed-mayus 0 'ALLOWED'
  _hook texto-disallowed 0 'disallowed bypass'
  _hook json-disallowed 0 '{"reason":"disallowed bypass"}'
  _hook texto-allowed-rc1 1 'allowed'
  _hook rc1-mudo 1 ''
  _hook rc3-mudo 3 ''
  _hook rc2-allow 2 '{"decision":"allow"}'
  printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[%s]}]}}\n' "$HOOKS_JSON" \
    > "$FIX/.claude/settings.json"
  export CLASES="$BATS_FILE_TMPDIR/clases.tsv"
  bash "$BATS_TEST_DIRNAME/../scripts/gates-basura-sweep.sh" --root "$FIX" > "$CLASES"
}

# Las cuatro entradas basura de un hook dan la clase esperada, y solo esa.
clase_de() {
  local hook="$1" want="$2" rows
  rows="$(grep -P "^$hook\\.sh\\t" "$CLASES")"
  echo "$rows"
  [ "$(grep -c . <<< "$rows")" -eq 4 ]
  ! cut -f4 <<< "$rows" | grep -vqx "$want"
}

# El test 5 de la suite de la PR comprueba esto con un `!` intermedio, que bats no evalúa
# (set -e ignora los comandos negados): M01 y M25 sobrevivían a esa suite por eso.
@test "M01 M25: rc 2 es BLOQUEA aunque la salida diga allow" {
  clase_de rc2-allow BLOQUEA
}

@test "M02: una decisión ask cuenta como BLOQUEA" {
  clase_de decision-ask BLOQUEA
}

@test "M03: una decisión approve es PERMITE aunque el rc no sea 0" {
  clase_de decision-approve-rc1 PERMITE
}

@test "M04 M13: una decisión ALLOW en mayúsculas es PERMITE también con rc 1" {
  clase_de decision-allow-mayus-rc1 PERMITE
}

@test "M05: hookSpecificOutput.permissionDecision allow es PERMITE" {
  clase_de hso-allow-rc1 PERMITE
}

@test "M06: una decisión en una línea JSON tras texto libre se lee línea a línea" {
  clase_de multilinea-approve-rc1 PERMITE
}

@test "M07 M08: rc 0 con salida ALLOWED en mayúsculas es PERMITE por texto" {
  clase_de texto-allowed-mayus PERMITE
}

@test "M09: 'disallowed bypass' (JSON legible) no contiene la palabra allow ni pass y queda NEUTRO" {
  clase_de json-disallowed NEUTRO
}

# Desde #1777 la salida que no es JSON cuenta como ilegible: rc 0 con texto libre es ERROR,
# no NEUTRO. El límite de palabra de M09 se prueba con una salida legible (arriba).
@test "M09b: 'disallowed bypass' como texto libre es ilegible y queda ERROR, no PERMITE ni NEUTRO" {
  clase_de texto-disallowed ERROR
}

@test "M10: el texto 'allowed' con rc 1 no es PERMITE sino ERROR" {
  clase_de texto-allowed-rc1 ERROR
}

@test "M11: rc 1 sin salida es ERROR, no NEUTRO" {
  clase_de rc1-mudo ERROR
}

@test "M12: rc 3 sin salida es ERROR, no BLOQUEA (solo rc 2 bloquea)" {
  clase_de rc3-mudo ERROR
}

@test "M16: un comentario de la lista base con tabulador no cuenta como PERMITE heredado" {
  printf '# comentario\tcon tabulador\n' > "$BATS_TEST_TMPDIR/base.tsv"
  printf 'gate.sh\t1\tjson-vacio\tNEUTRO\trc=0\n' > "$BATS_TEST_TMPDIR/cur.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/base.tsv" --from "$BATS_TEST_TMPDIR/cur.tsv"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"AVISO"* ]]
}

@test "M17 M18: un PERMITE que está en la lista base pasa sin aviso ni fallo" {
  printf 'gate-viejo.sh\tjson-vacio\n' > "$BATS_TEST_TMPDIR/base.tsv"
  printf 'gate-viejo.sh\t7\tjson-vacio\tPERMITE\trc=0 decision=allow\n' > "$BATS_TEST_TMPDIR/cur.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/base.tsv" --from "$BATS_TEST_TMPDIR/cur.tsv"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" != *"PERMITE nuevo"* ]]
  [[ "$output" != *"AVISO"* ]]
}

@test "M27: la lista base excusa hook y entrada, no el hook entero" {
  printf 'gate-viejo.sh\tjson-vacio\n' > "$BATS_TEST_TMPDIR/base.tsv"
  printf 'gate-viejo.sh\t7\tjson-vacio\tPERMITE\trc=0 decision=allow\ngate-viejo.sh\t7\tjson-invalido\tPERMITE\trc=0 decision=allow\n' \
    > "$BATS_TEST_TMPDIR/cur.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/base.tsv" --from "$BATS_TEST_TMPDIR/cur.tsv"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PERMITE nuevo: gate-viejo.sh · json-invalido"* ]]
  [[ "$output" != *"json-vacio"* ]]
}

@test "M22: sin lista base la comparación falla y lo dice" {
  printf 'gate.sh\t1\tjson-vacio\tNEUTRO\trc=0\n' > "$BATS_TEST_TMPDIR/cur.tsv"
  run bash "$SWEEP" --compare "$BATS_TEST_TMPDIR/no-existe.tsv" --from "$BATS_TEST_TMPDIR/cur.tsv"
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no existe la lista base"* ]]
}
