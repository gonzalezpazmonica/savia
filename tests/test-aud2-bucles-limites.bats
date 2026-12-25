#!/usr/bin/env bats
# Auditoría externa de bucles y límites (Codex, 2026-12-11): P1 recursión, DOD, repeat-guard; P2 DOD/quality-gate.
# Cada test usa la entrada exacta de la reproducción de la auditoría. Todo en directorios temporales.
# Ref: docs/specs/SPEC-RECURSION-GUARD.spec.md, docs/specs/SE-445-autonomous-execution-safeguards.spec.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOKS="${AUD2_HOOKS_DIR:-$ROOT/.claude/hooks}"
  FIX="$BATS_TEST_TMPDIR/fix"; mkdir -p "$FIX"
  export TMPDIR="$FIX/tmp"; mkdir -p "$TMPDIR"
  export SAVIA_DOD_GATE_LOG_DIR="$FIX/log"
  unset SAVIA_LOOP_CONTEXT OPENCODE_TOOL_INPUT SAVIA_LOOP_MAX_DEPTH
}

# ── P1 recursion-guard: tope de profundidad ─────────────────────────────────
@test "P1 recursion: Agent con SAVIA_LOOP_CONTEXT=overnight-sprint:3 se bloquea sin nombrar bucles" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:3"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"delegate a subtask to another agent, which delegates again"}}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"profundidad"* ]]
}

@test "P1 recursion: Task en profundidad 3 también se bloquea; Read no" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:3"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Task","tool_input":{"prompt":"x"}}'
  [ "$status" -eq 2 ]
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'
  [ "$status" -eq 0 ]
}

@test "P1 recursion: Agent en profundidad 1 sigue permitido (un bucle lanza agentes)" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:1"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 0 ]
}

@test "P1 recursion: profundidad ilegible bloquea Agent (fail-closed)" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:abc"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 2 ]
}

@test "P1 recursion: SAVIA_LOOP_MAX_DEPTH sube el tope" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:3" SAVIA_LOOP_MAX_DEPTH=5
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 0 ]
}

# Revisión r1 (P2-3): sin jq el tope de profundidad debe seguir aplicándose (dependencia ausente = bloquea).
nojq_path() {
  local d="$FIX/nojq"; mkdir -p "$d"
  local c
  for c in timeout cat grep; do ln -sf "$(command -v "$c")" "$d/$c"; done
  printf '%s' "$d"
}

@test "P2 recursion: sin jq, Agent en profundidad 3 se bloquea (fail-closed)" {
  export SAVIA_LOOP_CONTEXT="overnight-sprint:3"
  local bash_bin; bash_bin="$(command -v bash)"
  run env PATH="$(nojq_path)" "$bash_bin" "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"delegate again"}}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"profundidad"* ]]
}

@test "P2 recursion: sin jq, Read en profundidad 3 y Agent en profundidad 1 siguen permitidos" {
  local bash_bin; bash_bin="$(command -v bash)"
  export SAVIA_LOOP_CONTEXT="overnight-sprint:3"
  run env PATH="$(nojq_path)" "$bash_bin" "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Read","tool_input":{"file_path":"/tmp/x"}}'
  [ "$status" -eq 0 ]
  export SAVIA_LOOP_CONTEXT="overnight-sprint:1"
  run env PATH="$(nojq_path)" "$bash_bin" "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 0 ]
}

# ── DOD gate ────────────────────────────────────────────────────────────────
mk_transcript() {
  local f="$FIX/t.jsonl"
  printf '%s\n' '{"type":"user","message":{"content":[{"type":"text","text":"pregunta"}]}}' > "$f"
  python3 - "$f" "$1" <<'PY'
import json, sys
open(sys.argv[1], "a").write(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": sys.argv[2]}]}}) + "\n")
PY
  printf '%s' "$f"
}

@test "P1 dod: un bloqueo DOD-001 previo no desactiva DOD-004 en la misma sesión" {
  local t; t=$(mk_transcript "El worker está en marcha.")
  : > "$TMPDIR/stop-dod-gate-audit.count"
  run bash -c "cd '$FIX' && bash '$HOOKS/stop-dod-gate.sh'" <<< "{\"session_id\":\"audit\",\"transcript_path\":\"$t\",\"stop_hook_active\":false}"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
  [[ "$output" == *"DOD-004"* ]]
}

@test "P1 dod: con contador previo, DOD-001 no vuelve a bloquear (máx. 1 por sesión)" {
  local t; t=$(mk_transcript "La próxima vez lo haré mejor.")
  : > "$TMPDIR/stop-dod-gate-audit.count"
  git init -q "$FIX/r"
  run bash -c "cd '$FIX/r' && SAVIA_DOD_GATE_MODE=block bash '$HOOKS/stop-dod-gate.sh'" <<< "{\"session_id\":\"audit\",\"transcript_path\":\"$t\",\"stop_hook_active\":false}"
  [ "$status" -eq 0 ]
  [[ "$output" != *"decision"* ]]
}

@test "P2 dod: transcript inexistente emite señal explícita de evaluación desconocida" {
  run bash -c "cd '$FIX' && bash '$HOOKS/stop-dod-gate.sh'" <<< '{"session_id":"audit","transcript_path":"/does/not/exist","stop_hook_active":false}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"DOD-000"* ]]
}

# ── P2 stop-quality-gate ─────────────────────────────────────────────────────
mk_repo() {
  local r="$FIX/repo"; git init -q "$r"
  git -C "$r" config user.email t@t; git -C "$r" config user.name t
  echo clean > "$r/f.txt"; git -C "$r" add f.txt; git -C "$r" commit -qm init
  printf '%s' "$r"
}

@test "P2 quality-gate: secreto en cambio sin stage bloquea" {
  local r; r=$(mk_repo)
  echo 'password="Abcdef123"' > "$r/f.txt"
  run bash -c "cd '$r' && SAVIA_HOOK_PROFILE=strict bash '$HOOKS/stop-quality-gate.sh'" <<< '{"stop_hook_active":false}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision": "block"'* ]]
}

@test "P2 quality-gate: error de git no se toma por árbol limpio" {
  local r; r=$(mk_repo)
  echo garbage > "$r/.git/index"
  run bash -c "cd '$r' && SAVIA_HOOK_PROFILE=strict bash '$HOOKS/stop-quality-gate.sh'" <<< '{"stop_hook_active":false}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"desconocid"* ]]
}

# ── P1 repeat-tool-guard: fallo cerrado ──────────────────────────────────────
@test "P1 repeat: el helper devuelve 2 (no 1) si no puede crear el directorio de estado" {
  run python3 "$ROOT/scripts/repeat-tool-guard.py" --mode pre --session err --tool Read --args '{}' --state-dir /dev/null/x
  [ "$status" -eq 2 ]
  [[ "$output" == *"estado"* ]]
}

@test "P1 repeat: el helper devuelve 2 si no puede guardar el estado" {
  mkdir -p "$FIX/st/err.pre.json"  # el estado no se puede reemplazar: es un directorio
  run python3 "$ROOT/scripts/repeat-tool-guard.py" --mode pre --session err --tool Read --args '{}' --state-dir "$FIX/st"
  [ "$status" -eq 2 ]
}

@test "P1 repeat: el wrapper bloquea si el helper termina con un código distinto de 0 y 2" {
  mkdir -p "$FIX/w/scripts" "$FIX/w/.claude"
  printf 'import sys\nsys.exit(1)\n' > "$FIX/w/scripts/repeat-tool-guard.py"
  git -C "$FIX/w" init -q -b agent/x
  run bash -c "CLAUDE_PROJECT_DIR='$FIX/w' bash '$HOOKS/repeat-tool-guard.sh'" <<< '{"hook_event_name":"PreToolUse","session_id":"s","tool_name":"Read","tool_input":{}}'
  [ "$status" -eq 2 ]
}

# ── Límites y modo estricto de los hooks probados ────────────────────────────
@test "los hooks probados declaran modo estricto" {
  local h
  for h in recursion-guard stop-dod-gate stop-quality-gate repeat-tool-guard; do
    grep -q '^set -uo pipefail' "$HOOKS/$h.sh"
  done
}

@test "boundary recursion: la profundidad igual al tope bloquea y una menos pasa" {
  export SAVIA_LOOP_MAX_DEPTH=2 SAVIA_LOOP_CONTEXT="overnight-sprint:2"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 2 ]
  export SAVIA_LOOP_CONTEXT="overnight-sprint:1"
  run bash "$HOOKS/recursion-guard.sh" <<< '{"tool_name":"Agent","tool_input":{"description":"fix a test"}}'
  [ "$status" -eq 0 ]
}

@test "error repeat: con entrada empty el wrapper bloquea en modo autónomo" {
  git init -q -b agent/x "$FIX/e"
  run bash -c "CLAUDE_PROJECT_DIR='$FIX/e' bash '$HOOKS/repeat-tool-guard.sh' </dev/null"
  [ "$status" -eq 2 ]
  [[ "$output" == *"entrada vacia"* ]]
}

# ── Changelog (revisión r1, P2-1) ───────────────────────────────────────────
@test "P2 changelog: el fragmento cuenta los cinco arreglos y no anuncia un parche aparte" {
  local f="$ROOT/CHANGELOG.d/20261211-aud2-bucles-limites.md"
  [ -f "$f" ]
  run grep -c "parche aparte" "$f"
  [ "$output" = "0" ]
  grep -qi "profundidad" "$f"
  grep -qi "DOD-001" "$f"
  grep -qi "transcript" "$f"
  grep -qi "sin stage" "$f"
  grep -qi "error de git" "$f"
}
