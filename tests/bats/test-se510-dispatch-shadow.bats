#!/usr/bin/env bats
# Ref: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md (S3: D3, AC-9)
# Sombra offline: la misma entrada a los hooks sueltos de settings.json y al despachador.
# Cada discrepancia se clasifica `esperada-exit1` o `inesperada`; cualquiera da exit 1.

setup_file() {
  export REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export REAL_OUT="$BATS_FILE_TMPDIR/real"
  local rc=0
  # Solo el corpus de D1: con el de paridad son varios minutos (la orden sin --corpus corre los dos).
  python3 "$REPO/scripts/ablation_kernel.py" shadow --root "$REPO" --out "$REAL_OUT" \
    --corpus "$REPO/config/guard-allow-corpus.json" \
    >"$BATS_FILE_TMPDIR/real.log" 2>&1 || rc=$?
  echo "$rc" >"$BATS_FILE_TMPDIR/real.rc"
}

setup() {
  TMP=$(mktemp -d)
  FIX="$TMP/fix"
}

teardown() {
  rm -rf "$TMP"
}

# mini_repo <cuerpo del hook guard.sh> — repo sintético con un hook, despachador, tabla y corpus.
mini_repo() {
  mkdir -p "$FIX/.claude/hooks" "$FIX/hooks/dispatchers" "$FIX/scripts" "$FIX/config"
  cp "$REPO/hooks/dispatchers/dispatch-pretooluse.sh" "$FIX/hooks/dispatchers/"
  cp "$REPO/scripts/dispatch-table.py" "$FIX/scripts/"
  printf '#!/usr/bin/env bash\n%s\n' "$1" >"$FIX/.claude/hooks/guard.sh"
  cat >"$FIX/.claude/settings.json" <<'EOF'
{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [
  {"type": "command", "command": "bash \"$CLAUDE_PROJECT_DIR\"/.claude/hooks/guard.sh"}]}]}}
EOF
  python3 "$FIX/scripts/dispatch-table.py" write
  cat >"$TMP/corpus.json" <<'EOF'
{"schema": 1, "cases": [
 {"id": "A1", "category": "c", "type": "event", "event": "PreToolUse", "tool": "Bash",
  "input": {"command": "git status"}, "expect": "ALLOW", "origin": "sintético",
  "fixture": "repo-clean", "pair": "D1"},
 {"id": "D1", "category": "c", "type": "event", "event": "PreToolUse", "tool": "Bash",
  "input": {"command": "git push --force origin main"}, "expect": "BLOCK", "origin": "sintético",
  "fixture": "repo-clean"}]}
EOF
  git -C "$FIX" init -q
  git -C "$FIX" add -A
}

shadow() {
  run python3 "$REPO/scripts/ablation_kernel.py" shadow --root "$FIX" --corpus "$TMP/corpus.json" --out "$TMP/out"
}

field() {
  python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {"r": r}))' \
    "$TMP/out/se510-shadow-receipt.json" "$1"
}

@test "SE-510 AC-9: con los hooks y el despachador reales no hay ninguna discrepancia en el corpus D1" {
  cat "$BATS_FILE_TMPDIR/real.log"
  [ "$(cat "$BATS_FILE_TMPDIR/real.rc")" -eq 0 ]
  run python3 -c 'import json; r=json.load(open("'"$REAL_OUT"'/se510-shadow-receipt.json"))
ids={c["id"] for c in r["cases"]}
assert r["decision"]=="PASS" and r["unexpected"]==[] and r["expected_exit1"]==[], r["decision"]
assert {"F1a","F2","F3","B1","B5"} <= ids, ids
assert any(c["loose"]=="BLOCK" and c["dispatcher"]=="BLOCK" for c in r["cases"]); print("ok")'
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
}

@test "SE-510 AC-9: hook que no bloquea nada → sin discrepancias ni inventario (exit 0)" {
  mini_repo 'cat >/dev/null; exit 0'
  shadow
  [ "$status" -eq 0 ]
  [ "$(field 'r["decision"]')" = "PASS" ]
  [ "$(field 'r["exit1_inventory"]')" = "[]" ]
}

@test "SE-510 AC-9: hook que sale 1 → discrepancia esperada-exit1, inventariado con su motivo" {
  mini_repo 'cat >/dev/null; echo "fallo interno de prueba" >&2; exit 1'
  shadow
  [ "$status" -eq 1 ]
  [ "$(field 'r["decision"]')" = "DISCREPANCY" ]
  [ "$(field 'r["expected_exit1"]')" = "['A1', 'D1']" ]
  [ "$(field 'r["unexpected"]')" = "[]" ]
  [ "$(field '[(h["hook"], h["reason"]) for h in r["exit1_inventory"]]')" = "[('guard.sh', 'fallo interno de prueba')]" ]
}

@test "SE-510 AC-9: hook que sale 3 → discrepancia inesperada (solo exit 1 es la esperada)" {
  mini_repo 'cat >/dev/null; exit 3'
  shadow
  [ "$status" -eq 1 ]
  [ "$(field 'r["unexpected"]')" = "['A1', 'D1']" ]
  [ "$(field 'r["expected_exit1"]')" = "[]" ]
}

@test "SE-510 AC-9: un despachador que deja pasar lo que el hook bloquea → inesperada" {
  mini_repo 'grep -q -- "--force" && exit 2; exit 0'
  printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n' >"$FIX/hooks/dispatchers/dispatch-pretooluse.sh"
  git -C "$FIX" add -A
  shadow
  [ "$status" -eq 1 ]
  [ "$(field 'r["unexpected"]')" = "['D1']" ]
  [ "$(field '[(c["loose"], c["dispatcher"]) for c in r["cases"] if c["id"]=="D1"]')" = "[('BLOCK', 'ALLOW')]" ]
}

@test "SE-510 AC-9: ask del hook suelto que el despachador pierde → inesperada" {
  mini_repo 'cat >/dev/null; echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\"}}"'
  shadow
  [ "$status" -eq 0 ]
  [ "$(field 'sorted({(c["loose"], c["dispatcher"]) for c in r["cases"]})')" = "[('ASK', 'ASK')]" ]
  printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n' >"$FIX/hooks/dispatchers/dispatch-pretooluse.sh"
  git -C "$FIX" add -A
  shadow
  [ "$status" -eq 1 ]
  [ "$(field 'r["unexpected"]')" = "['A1', 'D1']" ]
}

@test "SE-510 AC-9: sin despachador en el árbol → INVALID (exit 2), nunca PASS" {
  mini_repo 'cat >/dev/null; exit 0'
  git -C "$FIX" rm -qf hooks/dispatchers/dispatch-pretooluse.sh
  shadow
  [ "$status" -eq 2 ]
  [[ "$output" == *"SHADOW_NO_DISPATCHER"* ]]
}

@test "SE-510 AC-9: sin --corpus la sombra cubre el corpus D1 y el de paridad" {
  run python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import ablation_kernel as k; print(",".join(k.SHADOW_CORPORA))' "$REPO/scripts"
  [ "$status" -eq 0 ]
  [ "$output" = "config/guard-allow-corpus.json,config/guard-parity-corpus.json" ]
}
