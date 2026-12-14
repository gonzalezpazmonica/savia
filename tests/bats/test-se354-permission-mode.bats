#!/usr/bin/env bats
# test-se354-permission-mode.bats — BATS tests for SE-354 Read-Only Permission Mode
# Ref: SE-354 — denegación estructural de tools de mutación en sesión read-only

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="$REPO_ROOT/.claude/hooks/permission-mode-gate.sh"
  export HOOK
}

# helper: run hook with given JSON input and mode
run_hook() {
  local mode="$1" json="$2"
  run env SAVIA_PERMISSION_MODE="$mode" bash "$HOOK" <<< "$json"
}

# ── T1: tools de mutación directas bloqueadas en read-only ────────────────────

@test "read-only: Write bloqueada (exit 2)" {
  run_hook read-only '{"tool_name":"Write","tool_input":{"path":"/tmp/x"}}'
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"SE-354"* ]]
}

@test "read-only: Edit bloqueada (exit 2)" {
  run_hook read-only '{"tool_name":"Edit","tool_input":{"path":"/tmp/x"}}'
  [[ "$status" -eq 2 ]]
}

@test "read-only: MultiEdit bloqueada (exit 2)" {
  run_hook read-only '{"tool_name":"MultiEdit","tool_input":{"path":"/tmp/x"}}'
  [[ "$status" -eq 2 ]]
}

# ── T2: Bash read-safe permitido en read-only ─────────────────────────────────

@test "read-only: git status permitido (exit 0)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
  [[ "$status" -eq 0 ]]
}

@test "read-only: git diff permitido (exit 0)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"git diff --stat"}}'
  [[ "$status" -eq 0 ]]
}

@test "read-only: ls permitido (exit 0)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"ls -la"}}'
  [[ "$status" -eq 0 ]]
}

@test "read-only: cat permitido (exit 0)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"cat file.txt"}}'
  [[ "$status" -eq 0 ]]
}

# ── T3: Bash de mutación bloqueado en read-only ───────────────────────────────

@test "read-only: git push bloqueado (exit 2)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}'
  [[ "$status" -eq 2 ]]
  [[ "$output" == *"SE-354"* ]]
}

@test "read-only: git commit bloqueado (exit 2)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}'
  [[ "$status" -eq 2 ]]
}

@test "read-only: git merge bloqueado (exit 2)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"git merge feature/x"}}'
  [[ "$status" -eq 2 ]]
}

@test "read-only: mv bloqueado (exit 2)" {
  run_hook read-only '{"tool_name":"Bash","tool_input":{"command":"mv a.txt b.txt"}}'
  [[ "$status" -eq 2 ]]
}

# ── T4: modo full no bloquea nada ─────────────────────────────────────────────

@test "full: Write permitida (exit 0)" {
  run_hook full '{"tool_name":"Write","tool_input":{"path":"/tmp/x"}}'
  [[ "$status" -eq 0 ]]
}

@test "full: git push permitido (exit 0)" {
  run_hook full '{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}'
  [[ "$status" -eq 0 ]]
}

# ── T5: fail-soft ─────────────────────────────────────────────────────────────

@test "read-only: JSON inválido → exit 2 (fail-closed)" {
  run env SAVIA_PERMISSION_MODE=read-only bash "$HOOK" <<< "NOT JSON"
  [[ "$status" -eq 2 ]]
}

@test "read-only: JSON truncado → exit 2 (fail-closed)" {
  run env SAVIA_PERMISSION_MODE=read-only bash "$HOOK" <<< '{"tool_name":"Bash","tool_input":{"command":"git sta'
  [[ "$status" -eq 2 ]]
}

@test "full: JSON inválido → exit 0 (el modo full no bloquea)" {
  run env SAVIA_PERMISSION_MODE=full bash "$HOOK" <<< "NOT JSON"
  [[ "$status" -eq 0 ]]
}

@test "modo vacío → exit 0 (default full)" {
  run env SAVIA_PERMISSION_MODE= bash "$HOOK" <<< '{"tool_name":"Write","tool_input":{"path":"/tmp/x"}}'
  [[ "$status" -eq 0 ]]
}

@test "read-only: input vacío → exit 2 (fail-closed)" {
  run env SAVIA_PERMISSION_MODE=read-only bash "$HOOK" <<< ""
  [[ "$status" -eq 2 ]]
}

@test "full: input vacío → exit 0" {
  run env SAVIA_PERMISSION_MODE=full bash "$HOOK" <<< ""
  [[ "$status" -eq 0 ]]
}

# ── T6: cadenas compuestas tras una consulta permitida (auditoría Codex) ─────

bash_cmd() { # JSON con el comando dado
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$1"
}

@test "read-only: consulta permitida con sufijo tras ; bloqueada (exit 2)" {
  run_hook read-only "$(bash_cmd 'git status --short; echo suffix-was-not-screened')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: consulta permitida && git push bloqueada (exit 2)" {
  run_hook read-only "$(bash_cmd 'git status && git push origin main')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: ls con tubería a tee bloqueado (exit 2)" {
  run_hook read-only "$(bash_cmd 'ls -la | tee out.txt')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: consulta permitida con redirección a fichero bloqueada (exit 2)" {
  run_hook read-only "$(bash_cmd 'cat a.txt > b.txt')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: sustitución de comandos tras consulta bloqueada (exit 2)" {
  run_hook read-only "$(bash_cmd 'git log $(rm -rf x)')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: salto de línea con segunda orden bloqueado (exit 2)" {
  run_hook read-only "$(bash_cmd $'git status\nrm -rf x')"
  [[ "$status" -eq 2 ]]
}

@test "read-only: tubería de consultas permitidas sigue pasando (exit 0)" {
  run_hook read-only "$(bash_cmd 'git log --oneline | head -5')"
  [[ "$status" -eq 0 ]]
}

@test "read-only: dos consultas permitidas con && siguen pasando (exit 0)" {
  run_hook read-only "$(bash_cmd 'git status && git diff --stat')"
  [[ "$status" -eq 0 ]]
}

@test "read-only: consulta con 2>&1 sigue pasando (exit 0)" {
  run_hook read-only "$(bash_cmd 'git status 2>&1')"
  [[ "$status" -eq 0 ]]
}

# ── T7: el matcher activo de settings.json cubre las tools de mutación ───────

@test "settings.json: el matcher del gate cubre Write, Edit, MultiEdit y Bash" {
  run python3 - "$REPO_ROOT/.claude/settings.json" <<'PY'
import json, re, sys
cfg = json.load(open(sys.argv[1]))
matchers = [e["matcher"] for e in cfg["hooks"]["PreToolUse"]
            if any("permission-mode-gate.sh" in h.get("command", "") for h in e["hooks"])]
assert matchers, "el gate no está registrado en PreToolUse"
for tool in ("Write", "Edit", "MultiEdit", "Bash"):
    assert any(re.fullmatch(m, tool) for m in matchers), f"el matcher {matchers} no cubre {tool}"
PY
  [[ "$status" -eq 0 ]]
}
