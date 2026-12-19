#!/usr/bin/env bats
# SE-498 — las suites del plano de control no tocan la marca del repo que las ejecuta.
#
# Causa raíz más probable (mecanismo reproducido por el test 1; no hay log de esa ejecución) del incidente 2026-12-01 (marca del repo real con control_dir=/tmp/bats-run-AUwxVq/test/1/control):
# el 2026-11-16 a las 21:28:20 (nacimiento de <git-common-dir>/savia-control) una prueba de mutación de F0
# lanzó `bats -f cwd tests/test-savia-control-state.bats` con el mutante «marca desde cwd» desde el worktree
# de SE-498. El test filtrado (test 1 de esa ejecución, de ahí test/1) hace `sc revoke` con el cwd heredado de
# bats, que era ese worktree: el mutante resolvió la marca desde el cwd (en un worktree enlazado
# --git-common-dir sale absoluto) y la creó en el .git común del repo real con el SAVIA_CONTROL_DIR temporal del
# test (época 1, stop_seq 1). bats borró el temporal y el plano quedó en LOST_STATE.
#
# Arreglo: setup_control deja a cada test en su propio `git init` dentro de BATS_TEST_TMPDIR (cwd neutro), así
# que ni un mutante ni una regresión que resuelva la marca desde el cwd alcanza el checkout que ejecuta la suite.

load fixtures/savia-control/setup

ORIG_HOME="$HOME"

# Hash de la marca de un repo (o «ausente»).
marker_hash() {
  local m
  m="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)/savia-control/installed"
  if [[ -f "$m" ]]; then sha256sum "$m" | cut -d' ' -f1; else echo ausente; fi
}

# Checkout simulado ($C) con las suites, el banco y el script, y un worktree suyo ($W) que comparte su .git,
# como el worktree de SE-498 F0 donde corrió la mutación.
make_checkout() {
  C="$T/checkout"
  git init -q -b main "$C"
  mkdir -p "$C/scripts/lib" "$C/tests/fixtures"
  cp "$SRC_ROOT/scripts/savia-control.py" "$SRC_ROOT/scripts/risk-tier.py" "$C/scripts/"
  # setup_control copia scripts/lib/uint.sh (#1783); el checkout mínimo debe tenerlo.
  cp "$SRC_ROOT/scripts/lib/uint.sh" "$C/scripts/lib/"
  if [[ -f "$SRC_ROOT/scripts/derived-paths.txt" ]]; then cp "$SRC_ROOT/scripts/derived-paths.txt" "$C/scripts/"; fi
  cp -r "$SRC_ROOT/tests/fixtures/savia-control" "$C/tests/fixtures/"
  cp "$SRC_ROOT/tests/test-savia-control-state.bats" "$C/tests/"
  git -C "$C" add -A && git -C "$C" commit -qm checkout
  W="$T/worktree"
  git -C "$C" worktree add -q -b wt "$W"
}

# Mutante de 2026-11-16: el git-common-dir se resuelve desde el cwd y no desde el script.
mutate_cwd() {
  python3 -I - "$1" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
a = '["git", "-C", SCRIPT_DIR, "rev-parse", "--git-common-dir"]'
assert s.count(a) == 1, "el patrón del mutante ya no existe"
open(p, "w").write(s.replace(a, '["git", "rev-parse", "--git-common-dir"]'))
PY
}

setup() {
  T="$BATS_TEST_TMPDIR"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
  export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
}

@test "regresión 2026-11-16: el mutante «marca desde cwd» lanzado desde un worktree no crea la marca común" {
  make_checkout
  mutate_cwd "$W/scripts/savia-control.py"
  [ "$(marker_hash "$C")" = ausente ]
  cd "$W"
  run env -u SAVIA_CONTROL_DIR -u SAVIA_EFFECT_LEDGER -u MERGE_SPRINT_HOME bats -f 'no desde el cwd' tests/test-savia-control-state.bats
  echo "$output"
  [ "$(marker_hash "$C")" = ausente ]
  # El test sigue matando al mutante: el cwd aislado no es el repo de la marca del revoke.
  [[ "$output" == *"not ok 1"* ]]
  # ...y por el mutante, no porque el banco no se pueda montar (P1-1 r1: el fallo de setup_control daba el mismo «not ok 1»).
  [[ "$output" != *"setup_control"* ]]
}

@test "negativo: sin mutante, la misma ejecución desde el worktree pasa y tampoco crea la marca común" {
  make_checkout
  cd "$W"
  run env -u SAVIA_CONTROL_DIR -u SAVIA_EFFECT_LEDGER -u MERGE_SPRINT_HOME bats -f 'no desde el cwd' tests/test-savia-control-state.bats
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(marker_hash "$C")" = ausente ]
}

@test "negativo del guardián: una escritura del script del worktree con un directorio de test sí cambia el hash" {
  make_checkout
  before="$(marker_hash "$C")"
  SAVIA_CONTROL_DIR="$T/control" HOME="$T/home" python3 -I "$W/scripts/savia-control.py" pause --reason fuga
  [ "$(marker_hash "$C")" != "$before" ]
}

@test "guardián: las suites del plano de control dejan intacta la marca del repo que las ejecuta" {
  before="$(marker_hash "$SRC_ROOT")"
  local suites=() f
  for f in "$SRC_ROOT"/tests/*.bats; do
    [[ "$f" == "$BATS_TEST_FILENAME" ]] && continue
    grep -q 'fixtures/savia-control/setup' "$f" && suites+=("$f")
  done
  [ "${#suites[@]}" -gt 5 ]
  # Alcance: vigila fugas futuras del código real, no la regresión del banco (la cubre el test 1). Coste ~220 s.
  # El cwd de cada test lo fija setup_control; este cd solo ancla la invocación de bats.
  cd "$SRC_ROOT"
  run env -u SAVIA_CONTROL_DIR -u SAVIA_EFFECT_LEDGER -u MERGE_SPRINT_HOME HOME="$ORIG_HOME" bats "${suites[@]}"
  # Con el detalle de cada fallo (aserción y líneas siguientes): sin él, el log de CI solo nombra el test y no su causa.
  echo "$output" | grep -E -A15 '^not ok' || true
  # Revisión Codex #1775 P2: una suite que falla no puede dejar pasar el guardián (antes solo se comparaba el hash).
  [ "$status" -eq 0 ]
  [ "$(marker_hash "$SRC_ROOT")" = "$before" ]
}
