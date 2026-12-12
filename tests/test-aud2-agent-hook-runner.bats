#!/usr/bin/env bats
# Auditoría externa 2 del runner de hooks de agente y utilidades hermanas.
# Cada test usa la entrada exacta de la reproducción del informe; todo en un directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export PROJECT_ROOT="$T/proj"
  mkdir -p "$PROJECT_ROOT/.opencode/agents" "$T/bin"
  printf -- '---\nname: sec\n---\n' > "$PROJECT_ROOT/.opencode/agents/sec.md"
  unset SAVIA_AGENT_HOOK_FAIL_OPEN
  export SAVIA_AGENT_HOOK_TIMEOUT=1
  EVT='{"tool":"Bash","tool_input":"ls"}'
}

teardown() { rm -rf "$T"; }

fake_cli() { # $1 = cuerpo del CLI falso (opencode)
  printf '#!/bin/bash\n%s\n' "$1" > "$T/bin/opencode"
  chmod +x "$T/bin/opencode"
}

# ── P1: fail-closed por defecto ──────────────────────────────────────────────

@test "P1a: timeout del agente sin FAIL_OPEN explícito deniega (exit 2)" {
  fake_cli 'sleep 10'
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 2 ]
  [[ "$output" == *'"decision":"deny"'* ]]
}

@test "P1a2: FAIL_OPEN=true explícito sigue permitiendo en timeout (opt-in)" {
  fake_cli 'sleep 10'
  SAVIA_AGENT_HOOK_FAIL_OPEN=true PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'agent_timeout_fail_open'* ]]
}

@test "P1a3: agente inexistente sin FAIL_OPEN explícito deniega" {
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent no-existe --event "$EVT"
  [ "$status" -eq 2 ]
}

# ── P1: respuesta sin decisión válida ────────────────────────────────────────

@test "P1b: respuesta {} con FAIL_OPEN=false deniega" {
  fake_cli 'echo "{}"'
  SAVIA_AGENT_HOOK_FAIL_OPEN=false PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 2 ]
}

@test "P1b2: decisión fuera de allow/deny con FAIL_OPEN=false deniega" {
  fake_cli 'echo "{\"decision\":\"maybe\",\"reason\":\"x\"}"'
  SAVIA_AGENT_HOOK_FAIL_OPEN=false PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 2 ]
}

@test "P1b3: texto libre sin JSON con FAIL_OPEN=false deniega" {
  fake_cli 'echo "todo parece bien"'
  SAVIA_AGENT_HOOK_FAIL_OPEN=false PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 2 ]
}

@test "P1b4: decisión allow válida sigue permitiendo con FAIL_OPEN=false" {
  fake_cli 'echo "{\"decision\":\"allow\",\"reason\":\"ok\"}"'
  SAVIA_AGENT_HOOK_FAIL_OPEN=false PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision":"allow"'* ]]
}

@test "P1b5: decisión deny válida deniega" {
  fake_cli 'echo "{\"decision\":\"deny\",\"reason\":\"no\"}"'
  SAVIA_AGENT_HOOK_FAIL_OPEN=true PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent sec --event "$EVT"
  [ "$status" -eq 2 ]
}

# ── P2: agent-wait-idle ──────────────────────────────────────────────────────

@test "P2a: el sueño no supera el tiempo restante (--timeout 1 --poll-interval 600)" {
  sleep 30 & P=$!
  start=$(date +%s)
  run timeout 15 bash "$REPO_ROOT/scripts/agent-wait-idle.sh" --pid "$P" --timeout 1 --poll-interval 600 --idle-threshold 100
  end=$(date +%s)
  kill "$P" 2>/dev/null
  [ "$status" -eq 1 ]
  [ $((end - start)) -lt 6 ]
}

@test "P2a2: duraciones no numéricas se rechazan con uso (exit 3)" {
  run bash "$REPO_ROOT/scripts/agent-wait-idle.sh" --pid $$ --timeout abc
  [ "$status" -eq 3 ]
  run bash "$REPO_ROOT/scripts/agent-wait-idle.sh" --pid $$ --poll-interval 0
  [ "$status" -eq 3 ]
}

@test "P2b: --log inexistente no se declara idle mientras el proceso sigue vivo" {
  sleep 30 & P=$!
  run timeout 15 bash "$REPO_ROOT/scripts/agent-wait-idle.sh" --pid "$P" --timeout 3 --poll-interval 1 --idle-threshold 1 --log "$T/no-existe.log"
  kill "$P" 2>/dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"timeout"* ]]
}

# ── P2: agent-tick ───────────────────────────────────────────────────────────

@test "P2c: heavy con estado imposible de escribir falla y no anuncia heavy" {
  mkdir "$T/estado-dir"
  cd "$REPO_ROOT"
  AGENT_TICK_STATE="$T/estado-dir" run bash scripts/agent-tick.sh --mode heavy
  [ "$status" -ne 0 ]
  [[ "$output" != *"TICK_MODE=heavy"* ]]
}

@test "P2c2: light con estado imposible de escribir falla" {
  mkdir "$T/estado-dir"
  cd "$REPO_ROOT"
  AGENT_TICK_STATE="$T/estado-dir" run bash scripts/agent-tick.sh --mode light
  [ "$status" -ne 0 ]
  [[ "$output" != *"TICK_MODE=light"* ]]
}

# ── P2: actualizador de frontmatter y symlinks ───────────────────────────────

@test "P2d: el actualizador no sigue symlinks fuera de .opencode/agents" {
  R="$T/repo"; mkdir -p "$R/.opencode/agents" "$T/fuera"
  printf -- '---\nname: x\ndescription: d\nmodel_tier: heavy\n---\ncuerpo\n' > "$T/fuera/objetivo.md"
  cp "$T/fuera/objetivo.md" "$T/fuera/original.md"
  ln -s "$T/fuera/objetivo.md" "$R/.opencode/agents/enlazado.md"
  REPO_ROOT="$R" run python3 "$REPO_ROOT/scripts/agent-frontmatter-update.py"
  cmp "$T/fuera/objetivo.md" "$T/fuera/original.md"
  [[ "$output" == *"symlink"* ]]
  [ "$status" -ne 0 ]
}

@test "P2d2: un fichero regular sigue actualizándose" {
  R="$T/repo"; mkdir -p "$R/.opencode/agents"
  printf -- '---\nname: x\ndescription: d\nmodel_tier: heavy\n---\ncuerpo\n' > "$R/.opencode/agents/normal.md"
  REPO_ROOT="$R" run python3 "$REPO_ROOT/scripts/agent-frontmatter-update.py"
  [ "$status" -eq 0 ]
  grep -q maxSteps "$R/.opencode/agents/normal.md"
}

# ── P2: aserción real del log del workspace ──────────────────────────────────

@test "P2e: ejecutar el runner no escribe en el log del workspace real" {
  LIVE="$REPO_ROOT/output/agent-hook-decisions.jsonl"
  before="$(cksum "$LIVE" 2>/dev/null || echo ausente)"
  SAVIA_AGENT_HOOK_FAIL_OPEN=true run bash "$REPO_ROOT/scripts/agent-hook-runner.sh" --agent no-existe --event "$EVT"
  [ -f "$PROJECT_ROOT/output/agent-hook-decisions.jsonl" ]
  after="$(cksum "$LIVE" 2>/dev/null || echo ausente)"
  [ "$before" = "$after" ]
}
