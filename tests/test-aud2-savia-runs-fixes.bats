#!/usr/bin/env bats
# Ref: auditoría externa Codex 2026-12-11 (aud2 savia-runs) — 6 hallazgos P2
# Cubre dev-session-discard.sh (H1, H2) y savia-runs.sh (H3-H6). Todo en directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  D="$REPO_ROOT/scripts/dev-session-discard.sh"
  CLI="$REPO_ROOT/scripts/savia-runs.sh"
  T="$(mktemp -d)"
  export CLAUDE_PROJECT_DIR="$T/proj"
  mkdir -p "$T/proj/.claude/sessions" "$T/proj/output/dev-sessions"
  export SAVIA_RUNS_LEDGER="$T/data/agent-runs-ledger.jsonl"
}
teardown() { rm -rf "$T"; }

# ── H1: ID con traversal / lock vivo ─────────────────────────────────────
@test "H1: ID con ../ se rechaza y no archiva estado fuera" {
  mkdir -p "$T/proj/outside"
  echo '{"slices":[]}' > "$T/proj/outside/state.json"
  run bash "$D" "../../outside"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid session ID"* ]]
  [ -f "$T/proj/outside/state.json" ]
  [ ! -f "$T/proj/outside/state.json.discarded" ]
}

@test "H1: ID con barra o '..' se rechaza" {
  run bash "$D" "a/b"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid session ID"* ]]
  run bash "$D" ".."
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid session ID"* ]]
}

@test "H1: lock con PID vivo no se descarta" {
  echo "{\"pid\":$$}" > "$T/proj/.claude/sessions/live.lock"
  run bash "$D" "live"
  [ "$status" -ne 0 ]
  [ -f "$T/proj/.claude/sessions/live.lock" ]
}

# ── H2: log obligatorio ──────────────────────────────────────────────────
@test "H2: si el log no se puede escribir, aborta sin tocar estado" {
  mkdir -p "$T/proj/output/dev-sessions/s1" "$T/proj/output/dev-sessions/discard-log.jsonl"
  echo '{"slices":[]}' > "$T/proj/output/dev-sessions/s1/state.json"
  run bash "$D" "s1"
  [ "$status" -ne 0 ]
  [[ "$output" != *"OK:"* ]]
  [ -f "$T/proj/output/dev-sessions/s1/state.json" ]
}

# ── savia-runs ───────────────────────────────────────────────────────────
status_of() { bash "$CLI" list --json | python3 -c "import json,sys; print({r['run_id']:r['derived_status'] for r in json.load(sys.stdin)}[sys.argv[1]])" "$1"; }

@test "H3: active con updated_at antiguo no es working: needs_input con traza stale" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" state "$R" active
  python3 - "$SAVIA_RUNS_LEDGER" <<'PY'
import sys, json
p = sys.argv[1]
rs = [json.loads(l) for l in open(p)]
for r in rs: r["updated_at"] = "2020-01-01T00:00:00Z"
open(p, "w").write("".join(json.dumps(r) + "\n" for r in rs))
PY
  [ "$(status_of "$R")" = "needs_input" ]
  run bash "$CLI" show "$R"
  [[ "$output" == *"stale"* ]]
}

@test "H3: active reciente sigue working" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" state "$R" active
  [ "$(status_of "$R")" = "working" ]
}

@test "H4: PR merged con CI failing se ve como ci_failed" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" pr "$R" 17 --state merged --ci failing
  [ "$(status_of "$R")" = "ci_failed" ]
}

@test "H5: ci passing sin evidencia queda marcado como declarado" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" pr "$R" 17 --ci passing
  run bash "$CLI" list --json
  [[ "$output" == *'"ci_source": "declared"'* ]]
  run bash "$CLI" show "$R"
  [[ "$output" == *"declared"* ]]
}

@test "R1: show formatea la línea pr completa (declarado)" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" pr "$R" 17 --ci passing
  run bash "$CLI" show "$R"
  [[ "$output" == *"#17 state=open ci=passing(declared)"* ]]
  [[ "$output" != *"%("* ]]
}

@test "R1: show formatea la línea pr completa (evidencia)" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" pr "$R" 17 --ci passing --ci-evidence "gh-run-123"
  run bash "$CLI" show "$R"
  [[ "$output" == *"#17 state=open ci=passing(evidence)"* ]]
  [[ "$output" != *"%("* ]]
}

@test "H5: ci passing con --ci-evidence queda como verificado" {
  R=$(bash "$CLI" start overnight dev t)
  bash "$CLI" pr "$R" 17 --ci passing --ci-evidence "gh-run-123"
  run bash "$CLI" list --json
  [[ "$output" == *'"ci_source": "evidence"'* ]]
}

@test "H6: línea corrupta en el ledger hace fallar status --json y list" {
  R=$(bash "$CLI" start overnight dev t)
  echo '{bad json' >> "$SAVIA_RUNS_LEDGER"
  run bash "$CLI" status --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"line 2"* ]]
  run bash "$CLI" list --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"line 2"* ]]
}
