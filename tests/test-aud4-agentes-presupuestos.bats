#!/usr/bin/env bats
# Auditoría externa 2026-12-15 (agentes y presupuestos): P1 time-budget,
# P2 depth-limit, surface-guard (x2), budget-lookup, degradation-canary.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
}

teardown() {
  rm -rf "$T"
}

# ── P1: time-budget debe matar con SIGKILL tras la gracia ───────────────────
@test "time-budget: un comando que ignora SIGTERM muere por el plazo (SIGKILL)" {
  export AGENT_RUN_LOG_DIR="$T" AGENT_RUN_LOG_FILE="$T/log.tsv"
  start=$(date +%s)
  run bash "$REPO/scripts/agent-time-budget.sh" run --budget 1 \
    --cmd 'python3 -c "import signal,time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(8)"'
  elapsed=$(( $(date +%s) - start ))
  [[ "$output" == *"BUDGET_STATUS: timeout"* ]]
  [ "$elapsed" -lt 6 ]
}

# ── P2: ciclos en el grafo de invocación ────────────────────────────────────
_mk_agents() {
  mkdir -p "$T/agents" "$T/docs"
  for spec in "$@"; do
    name="${spec%%=*}"; list="${spec#*=}"
    {
      echo "---"
      echo "name: $name"
      if [[ -n "$list" ]]; then
        echo "permission.task:"
        echo "  allowlist: [$list]"
      fi
      echo "---"
    } > "$T/agents/$name.md"
  done
}

@test "depth-limit: un autoenlace a -> a se rechaza" {
  _mk_agents "a=a"
  run env REPO_ROOT="$T" AGENTS_DIR="$T/agents" bash "$REPO/scripts/agent-depth-limit.sh" --output "$T/o.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cycle"* ]]
}

@test "depth-limit: un ciclo a -> b -> a se rechaza" {
  _mk_agents "a=b" "b=a"
  run env REPO_ROOT="$T" AGENTS_DIR="$T/agents" bash "$REPO/scripts/agent-depth-limit.sh" --output "$T/o.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"cycle"* ]]
}

@test "depth-limit: un grafo acíclico sigue pasando" {
  _mk_agents "a=b" "b="
  run env REPO_ROOT="$T" AGENTS_DIR="$T/agents" bash "$REPO/scripts/agent-depth-limit.sh" --output "$T/o.md"
  [ "$status" -eq 0 ]
}

# ── P2: surface-guard falla cerrado ─────────────────────────────────────────
@test "surface-guard: si git falla, verify no acepta superficie vacía" {
  mkdir -p "$T/nogit"
  run env SAVIA_WORKSPACE_DIR="$T/nogit" SAVIA_EVO_DIR="$T/evo" GIT_CEILING_DIRECTORIES="$T" \
    bash "$REPO/scripts/agent-surface-guard.sh" verify
  [ "$status" -ne 0 ]
}

@test "surface-guard: un enlace simbólico staged se rechaza" {
  git -C "$T" init -q
  mkdir -p "$T/output" "$T/fuera"
  ln -s "$T/fuera" "$T/output/escape"
  git -C "$T" add -f output/escape
  run env SAVIA_WORKSPACE_DIR="$T" SAVIA_EVO_DIR="$T/evo" \
    bash "$REPO/scripts/agent-surface-guard.sh" verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"symlink"* ]]
}

# ── P2: budget-lookup distingue ausente de inválido ─────────────────────────
@test "budget-lookup: token_budget inválido no devuelve 0 silencioso" {
  mkdir -p "$T/.opencode/agents"
  printf -- '---\nname: x\ntoken_budget: not-a-number\n---\n' > "$T/.opencode/agents/x.md"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO/scripts/agent-budget-lookup.sh" x
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid"* ]]
}

@test "budget-lookup: token_budget ausente sigue devolviendo 0" {
  mkdir -p "$T/.opencode/agents"
  printf -- '---\nname: y\n---\n' > "$T/.opencode/agents/y.md"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO/scripts/agent-budget-lookup.sh" y
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
}

# ── P2: canary no da por sano un 127 ────────────────────────────────────────
_canary_repo() {
  mkdir -p "$T/scripts"
  cp "$REPO/scripts/router-mode-classifier.py" "$REPO/scripts/semantic-fault-handlers.py" "$T/scripts/"
}

@test "canary: glm-validate ausente degrada" {
  _canary_repo
  run env REPO_ROOT="$T" bash "$REPO/scripts/agent-degradation-canary.sh" --json
  [ "$status" -eq 1 ]
  [[ "$output" == *'"degraded":true'* ]]
}

@test "canary: glm-validate que devuelve 127 degrada" {
  _canary_repo
  printf '#!/usr/bin/env bash\nexit 127\n' > "$T/scripts/glm-validate.sh"
  run env REPO_ROOT="$T" bash "$REPO/scripts/agent-degradation-canary.sh" --json
  [ "$status" -eq 1 ]
}

@test "canary: glm-validate con exit 1 sigue siendo sano" {
  _canary_repo
  printf '#!/usr/bin/env bash\nexit 1\n' > "$T/scripts/glm-validate.sh"
  run env REPO_ROOT="$T" bash "$REPO/scripts/agent-degradation-canary.sh" --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"degraded":false'* ]]
}
