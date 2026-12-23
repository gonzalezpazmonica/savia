#!/usr/bin/env bats
# Ref: revisión r1 del tren final (P1-2 y P2-3). Fallos reales detrás de las líneas
# que marcaba scripts/lint-dato-en-filtro.sh, y el chmod por ruta de spill-save.sh.

REPO="$BATS_TEST_DIRNAME/.."

setup() {
  cd "$BATS_TEST_TMPDIR" || return 1
}

@test "ci-bats-sombra-grupo: una raíz con # en la ruta no rompe el reparto FULL" {
  R="$BATS_TEST_TMPDIR/copia#1"
  mkdir -p "$R/tests"
  git -C "$R" init -q
  printf '@test "a" { true; }\n' > "$R/tests/test-a.bats"
  cd "$R"
  run bash "$REPO/scripts/ci-bats-sombra-grupo.sh" --plan 1 FULL
  [ "$status" -eq 0 ]
  [[ "$output" == *"SOMBRA-PLAN b0 tests/test-a.bats"* ]]
  [[ "$output" == *"SOMBRA-PLAN-TOTAL b0 1"* ]]
}

@test "dev-session-discard: sin el escritor python, un motivo con barra y salto sigue dando JSON válido" {
  P="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$P/output/dev-sessions/s1" "$P/.claude/sessions" "$BATS_TEST_TMPDIR/bin"
  printf '{"slices":[{"status":"completed"}],"total_slices":2}\n' > "$P/output/dev-sessions/s1/state.json"
  real="$(command -v python3)"
  # python3 de pega: falla solo en la llamada que escribe el registro de descarte
  printf '#!/usr/bin/env bash\n[ -n "${_DS_SID:-}" ] && exit 1\nexec %q "$@"\n' "$real" \
    > "$BATS_TEST_TMPDIR/bin/python3"
  chmod +x "$BATS_TEST_TMPDIR/bin/python3"
  reason=$'ruta C:\\tmp\\\nsegunda "linea" y barra final \\'
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" CLAUDE_PROJECT_DIR="$P" \
    bash "$REPO/scripts/dev-session-discard.sh" s1 "$reason"
  [ "$status" -eq 0 ]
  LOG="$P/output/dev-sessions/discard-log.jsonl"
  [ "$(wc -l < "$LOG")" -eq 1 ]
  EXPECTED="$reason" "$real" -I -c '
import json, os, sys
d = json.loads(open(sys.argv[1], encoding="utf-8").read())
assert d["reason"] == os.environ["EXPECTED"]
assert d["session_id"] == "s1" and d["slices_completed"] == 1 and d["slices_total"] == 2
assert d["had_state"] is True and d["had_lock"] is False
' "$LOG"
}

@test "spill-save: los permisos se fijan sobre el descriptor, nunca con chmod por ruta" {
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/spill/s1"
  chmod 0755 "$BATS_TEST_TMPDIR/spill/s1"
  real="$(command -v chmod)"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nexec %q "$@"\n' \
    "$BATS_TEST_TMPDIR/chmod.log" "$real" > "$BATS_TEST_TMPDIR/bin/chmod"
  "$real" +x "$BATS_TEST_TMPDIR/bin/chmod"
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" SPILL_ROOT="$BATS_TEST_TMPDIR/spill" \
    bash "$REPO/scripts/spill-save.sh" --session s1 --name o.txt <<<'contenido'
  [ "$status" -eq 0 ]
  [ ! -s "$BATS_TEST_TMPDIR/chmod.log" ]
  [ "$(stat -c %a "$BATS_TEST_TMPDIR/spill/s1")" = 700 ]
}
