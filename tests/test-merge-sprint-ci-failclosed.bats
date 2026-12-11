#!/usr/bin/env bats
# I3 (docs/propuestas/merge-sprint-rediseno-20261211.md): CI fail-closed. Funciones de merge-sprint.sh extraídas y
# ejecutadas contra un gh falso que fija salida y código de salida. Cada caso cita el hallazgo que cierra.
# Convención: toda negación lleva `|| false` (un `!` suelto a mitad de test no hace fallar a bats).

SCRIPT="$BATS_TEST_DIRNAME/../scripts/merge-sprint.sh"

setup() {
  BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
  export TRACE="$BATS_TEST_TMPDIR/trace"; : > "$TRACE"
  export GH="$BIN/gh" REPO=owner/repo
  # gh falso: imprime GH_OUT (con \t y \n interpretados) y sale con GH_RC. Registra cada llamada.
  cat > "$GH" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TRACE"
[[ -z "${GH_OUT-}" ]] || printf '%b\n' "$GH_OUT"
exit "${GH_RC:-0}"
FAKE
  chmod +x "$GH"
}

extract_function() {
  awk -v name="$1" '$0 ~ "^" name "\\(\\) \\{" { p=1 } p { print } p && /^}/ { exit }' "$SCRIPT"
}

# main_ci <out> <rc> → resultado
run_main_ci() { eval "$(extract_function main_ci)"; GH_OUT="$1" GH_RC="${2:-0}" main_ci aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; }
run_required() { eval "$(extract_function required_ok)"; GH_OUT="$1" GH_RC="${2:-0}" required_ok 17; }
run_ci_full() { eval "$(extract_function ci_full)"; GH_OUT="$1" GH_RC="${2:-0}" ci_full aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; }

@test "I3 main_ci: pagina y pasa solo si todas las páginas dicen pass" {
  [ "$(run_main_ci 'pass')" = pass ]
  grep -q -- '--paginate' "$TRACE"
  [ "$(run_main_ci 'pass\npass')" = pass ]
}

@test "I3 main_ci: un fail en cualquier página es fail; pending, error de gh o salida vacía son pending" {
  [ "$(run_main_ci 'pass\nfail')" = fail ]
  [ "$(run_main_ci 'fail\npass')" = fail ]
  [ "$(run_main_ci 'pass\npending')" = pending ]
  [ "$(run_main_ci '')" = pending ]
  [ "$(run_main_ci 'pass' 1)" = pending ]
}

@test "I3 main_ci: un token desconocido no es verde" {
  [ "$(run_main_ci 'success')" = fail ]
  [ "$(run_main_ci 'pass\nbogus')" = fail ]
}

@test "I3 required_ok: pass y skipping con código 0 son verdes; la salida pass con código 1 no" {
  [ "$(run_required 'CI\tpass')" = pass ]
  [ "$(run_required 'CI\tpass\nLint\tskipping')" = pass ]
  [ "$(run_required 'CI\tpass' 1)" = fail ]
}

@test "I3 required_ok: cancel, fail, estados desconocidos y códigos raros son fail" {
  [ "$(run_required 'CI\tcancel')" = fail ]
  [ "$(run_required 'CI\tweird')" = fail ]
  [ "$(run_required 'CI\tfail' 1)" = fail ]
  [ "$(run_required 'CI\tpass' 2)" = fail ]
  [ "$(run_required 'CI\tpass\nCI2\tcancel')" = fail ]
}

@test "I3 required_ok: sin líneas o con estado vacío es pending (K5); pending con código 8 es pending" {
  [ "$(run_required '')" = pending ]
  [ "$(run_required 'CI\t')" = pending ]
  [ "$(run_required 'CI\tpending' 8)" = pending ]
  [ "$(run_required 'CI\tpass\nLint\tpending' 8)" = pending ]
  [ "$(run_required 'CI\tpass' 8)" = fail ]   # 8 = pendiente según GitHub: sin ninguna línea pendiente es incoherente
}

@test "I3 required_ok: una línea sin tabulador (salida ajena mezclada) no pasa" {
  [ "$(run_required 'revocado\nCI\tpass')" = fail ]
}

@test "I3 ci_full: acepta success, skipped y neutral; rechaza vacío, error, conclusión vacía y no completados" {
  run_ci_full 'unit\tcompleted\tsuccess'
  run_ci_full 'unit\tcompleted\tskipped\nlint\tcompleted\tneutral'
  ! run_ci_full '' || false
  ! run_ci_full 'unit\tcompleted\tsuccess' 1 || false
  ! run_ci_full 'unit\tcompleted\t' || false
  ! run_ci_full 'unit\tin_progress\t' || false
  ! run_ci_full 'unit\tcompleted\tsuccess\nunit2\tcompleted\tcancelled' || false
}
