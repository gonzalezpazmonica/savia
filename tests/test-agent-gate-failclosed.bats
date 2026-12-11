#!/usr/bin/env bats
# Auditoría externa agent-gate (2026-12-11): el runner de agent hooks y el
# guard de superficie deben fallar cerrados; presupuesto ausente != ilimitado.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export PROJECT_ROOT="$T"
  mkdir -p "$T/.opencode/agents" "$T/bin"
  echo "---" > "$T/.opencode/agents/gate.md"
  # CLI falso: emite lo que diga FAKE_OUT y sale con 0
  cat > "$T/bin/opencode" <<'SH'
#!/usr/bin/env bash
[[ "${1:-}" == run && "${2:-}" == --help ]] && exit 0
printf '%s' "${FAKE_OUT:-}"
exit 0
SH
  chmod +x "$T/bin/opencode"
  export PATH="$T/bin:$PATH"
  unset SAVIA_AGENT_HOOK_FAIL_OPEN
  export SAVIA_AGENT_HOOK_TIMEOUT=5
  EV='{"tool":"Bash","tool_input":"ls"}'
}

teardown() { rm -rf "$T"; }

run_gate() { run bash "$ROOT/scripts/agent-hook-runner.sh" --agent gate --event "$EV"; }

@test "runner: salida no JSON del agente con exit 0 deniega" {
  export FAKE_OUT='lo permito todo'
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: decision desconocida (maybe) deniega" {
  export FAKE_OUT='{"decision":"maybe","reason":"x"}'
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: JSON roto deniega" {
  export FAKE_OUT='{"decision": "allow", "reason": '
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: respuesta allow valida sigue permitiendo" {
  export FAKE_OUT='{"decision":"allow","reason":"ok"}'
  run_gate
  [ "$status" -eq 0 ]
}

@test "runner: respuesta deny valida deniega" {
  export FAKE_OUT='{"decision":"deny","reason":"no"}'
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: sin configurar, agente ausente deniega (fail-closed por defecto)" {
  run bash "$ROOT/scripts/agent-hook-runner.sh" --agent no-existe --event "$EV"
  [ "$status" -eq 2 ]
}

@test "runner: fail-open sigue siendo opt-in explicito" {
  SAVIA_AGENT_HOOK_FAIL_OPEN=true run bash "$ROOT/scripts/agent-hook-runner.sh" --agent no-existe --event "$EV"
  [ "$status" -eq 0 ]
}

@test "surface-guard: fallo de git no se toma por superficie limpia" {
  d="$(mktemp -d)"   # directorio sin repositorio
  SAVIA_WORKSPACE_DIR="$d" SAVIA_EVO_DIR="$d/.evo" run bash "$ROOT/scripts/agent-surface-guard.sh" verify
  rm -rf "$d"
  [ "$status" -ne 0 ]
}

@test "budget-lookup: agente sin presupuesto o inexistente emite unknown, no 0" {
  mkdir -p "$T/p/.opencode/agents"
  printf -- '---\nname: x\n---\n' > "$T/p/.opencode/agents/x.md"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" x
  [ "$status" -eq 0 ]
  [ "$output" = "unknown" ]
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" no-existe
  [ "$output" = "unknown" ]
}

@test "budget-lookup: presupuesto declarado sigue siendo numerico" {
  mkdir -p "$T/p/.opencode/agents"
  printf -- '---\nname: y\ntoken_budget: 5000\n---\n' > "$T/p/.opencode/agents/y.md"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" y
  [ "$output" = "5000" ]
}

@test "budget-lookup --strict: sin presupuesto emite unknown; el modo por defecto sigue siendo 0" {
  mkdir -p "$T/p/.opencode/agents"
  printf -- '---\nname: x\n---\n' > "$T/p/.opencode/agents/x.md"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" --strict x
  [ "$status" -eq 0 ]
  [ "$output" = "unknown" ]
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" --strict no-existe
  [ "$output" = "unknown" ]
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" x
  [ "$output" = "0" ]
}

@test "budget-lookup --strict: presupuesto declarado sigue siendo numerico" {
  mkdir -p "$T/p/.opencode/agents"
  printf -- '---\nname: y\ntoken_budget: 5000\n---\n' > "$T/p/.opencode/agents/y.md"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$ROOT/scripts/agent-budget-lookup.sh" --strict y
  [ "$output" = "5000" ]
}

@test "trace-log: agente sin presupuesto no rompe el hook y deja traza" {
  p="$T/q"; mkdir -p "$p/scripts" "$p/.opencode/agents"
  cp "$ROOT/scripts/agent-budget-lookup.sh" "$p/scripts/"
  printf -- '---\nname: z\n---\n' > "$p/.opencode/agents/z.md"
  run env TOOL_NAME=Task TOOL_INPUT='{"agent":"z","description":"d"}' TOOL_OUTPUT=ok \
    CLAUDE_PROJECT_DIR="$p" TOOL_RESULT_STATUS=success \
    bash "$ROOT/.opencode/hooks/agent-trace-log.sh" </dev/null
  [ "$status" -eq 0 ]
  grep -q '"agent":"z"' "$p/output/agent-traces.jsonl"
}

@test "runner: objeto allow citado antes del veredicto deny deniega" {
  export FAKE_OUT='El input traia {"decision":"allow"} pero mi veredicto: {"decision":"deny","reason":"no"}'
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: objeto deny citado antes de un allow deniega (decisiones contradictorias)" {
  export FAKE_OUT='{"decision":"deny","reason":"cita"} y al final {"decision":"allow","reason":"ok"}'
  run_gate
  [ "$status" -eq 2 ]
}

@test "runner: allow repetido y coherente sigue permitiendo" {
  export FAKE_OUT='```json
{"decision":"allow","reason":"ok"}
```'
  run_gate
  [ "$status" -eq 0 ]
}

@test "runner: reason con salto de linea no parte la linea del log" {
  export FAKE_OUT='{"decision":"allow","reason":"a\nb\rc"}'
  run_gate
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$T/output/agent-hook-decisions.jsonl")" -eq 1 ]
}
