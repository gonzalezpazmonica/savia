#!/usr/bin/env bats
# test-aud3-agent-hook-runner.bats — arreglos de la auditoría externa de agent-hook-runner.sh
# Cada test usa una CLI simulada en un directorio temporal: sin red ni ~/.savia.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/agent-hook-runner.sh"
  T="$(mktemp -d)"
  export PROJECT_ROOT="$T"
  mkdir -p "$T/.opencode/agents" "$T/bin" "$T/rec"
  printf -- '---\nname: alpha\n---\nINSTRUCCIONES-ALFA-UNICAS\n' > "$T/.opencode/agents/alpha.md"
  printf -- '---\nname: beta\n---\nINSTRUCCIONES-BETA-UNICAS\n' > "$T/.opencode/agents/beta.md"
  cat > "$T/bin/claude" <<'STUB'
#!/bin/bash
# CLI simulada: guarda el prompt, responde STUB_OUT y sale con STUB_EXIT
n=$(ls "$STUB_REC" | wc -l)
printf '%s' "$2" > "$STUB_REC/prompt.$n"
if [ -n "${STUB_SLEEP:-}" ]; then sleep "$STUB_SLEEP"; fi
printf '%s' "${STUB_OUT:-}"
exit "${STUB_EXIT:-0}"
STUB
  chmod +x "$T/bin/claude"
  export STUB_REC="$T/rec"
  export PATH="$T/bin:/usr/bin:/bin"
  export SAVIA_AGENT_HOOK_TIMEOUT=5
  unset SAVIA_AGENT_HOOK_FAILOPEN
  EVENT='{"tool":"Bash","tool_input":"ls"}'
}

teardown() { rm -rf "$T"; }

# ── P1: código de salida distinto de cero ───────────────────────────────────

@test "P1: CLI con exit 7 y respuesta allow en modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false
  export STUB_EXIT=7 STUB_OUT='{"decision":"allow","reason":"ok","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
  [[ "$output" == *'"decision":"deny"'* ]]
}

@test "P1: CLI con exit 7 en modo abierto permite" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=true
  export STUB_EXIT=7 STUB_OUT='{"decision":"allow","reason":"ok","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 0 ]
}

# ── P1: respuesta inválida ──────────────────────────────────────────────────

@test "P1: respuesta vacía en modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT=''
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

@test "P1: texto sin JSON en modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='todo bien, adelante'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

@test "P1: decisión desconocida en modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"maybe","reason":"x","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

@test "P1: decisión desconocida en modo abierto permite" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=true STUB_OUT='{"decision":"maybe","reason":"x","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 0 ]
}

@test "P1: allow válido con identidad correcta en modo estricto permite" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"allow","reason":"seguro","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"decision":"allow"'* ]]
}

@test "P1: deny válido deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"deny","reason":"destructivo","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

# ── P1: identidad del agente ────────────────────────────────────────────────

@test "P1: el prompt incluye las instrucciones del agente solicitado y difiere entre agentes" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"allow","reason":"ok","agent":"alpha"}'
  bash "$SCRIPT" --agent alpha --event "$EVENT" >/dev/null 2>&1
  STUB_OUT='{"decision":"allow","reason":"ok","agent":"beta"}' bash "$SCRIPT" --agent beta --event "$EVENT" >/dev/null 2>&1
  grep -q 'INSTRUCCIONES-ALFA-UNICAS' "$T/rec/prompt.0"
  grep -q 'INSTRUCCIONES-BETA-UNICAS' "$T/rec/prompt.1"
  ! grep -q 'INSTRUCCIONES-BETA-UNICAS' "$T/rec/prompt.0"
}

@test "P1: allow de otro agente en modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"allow","reason":"ok","agent":"beta"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

@test "P1: allow sin campo agent sigue permitiendo en estricto (contrato de test-agent-gate-failclosed)" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"allow","reason":"ok"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 0 ]
}

@test "P1: nombre de agente con ruta relativa se rechaza" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false
  printf 'x\n' > "$T/fuera.md"
  run bash "$SCRIPT" --agent '../../fuera' --event "$EVENT"
  [ "$status" -ne 0 ]
  [ ! -s "$T/rec/prompt.0" ] 2>/dev/null || [ ! -e "$T/rec/prompt.0" ]
}

# ── P2: aridad ──────────────────────────────────────────────────────────────

@test "P2: --agent sin valor termina con error y no se cuelga" {
  run timeout 5 bash "$SCRIPT" --agent
  [ "$status" -ne 124 ]
  [ "$status" -ne 0 ]
}

@test "P2: --event sin valor termina con error y no se cuelga" {
  run timeout 5 bash "$SCRIPT" --agent alpha --event
  [ "$status" -ne 124 ]
  [ "$status" -ne 0 ]
}

# ── P2: validación del evento ───────────────────────────────────────────────

@test "P2: evento {} se rechaza (modo abierto: 1; estricto: deniega con 2)" {
  SAVIA_AGENT_HOOK_FAIL_OPEN=true run bash "$SCRIPT" --agent alpha --event '{}'
  [ "$status" -eq 1 ]
  SAVIA_AGENT_HOOK_FAIL_OPEN=false run bash "$SCRIPT" --agent alpha --event '{}'
  [ "$status" -eq 2 ]
  [[ "$output" == *'"decision":"deny"'* ]]
}

@test "P2: evento que no es objeto se rechaza (modo abierto: 1; estricto: deniega con 2)" {
  SAVIA_AGENT_HOOK_FAIL_OPEN=true run bash "$SCRIPT" --agent alpha --event '[1,2]'
  [ "$status" -eq 1 ]
  SAVIA_AGENT_HOOK_FAIL_OPEN=false run bash "$SCRIPT" --agent alpha --event '[1,2]'
  [ "$status" -eq 2 ]
  [[ "$output" == *'"decision":"deny"'* ]]
}

@test "P2: evento sin entrada de la herramienta se rechaza (modo abierto: 1; estricto: deniega con 2)" {
  SAVIA_AGENT_HOOK_FAIL_OPEN=true run bash "$SCRIPT" --agent alpha --event '{"tool":"Bash"}'
  [ "$status" -eq 1 ]
  SAVIA_AGENT_HOOK_FAIL_OPEN=false run bash "$SCRIPT" --agent alpha --event '{"tool":"Bash"}'
  [ "$status" -eq 2 ]
  [[ "$output" == *'"decision":"deny"'* ]]
}

# ── P2: registro ────────────────────────────────────────────────────────────

@test "P2: el registro es JSONL válido con motivo que contiene comillas, barras y ||" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false
  export STUB_OUT='{"decision":"deny","reason":"rm \"-rf\" || peligro \\ fin","agent":"alpha"}'
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
  python3 - "$T/output/agent-hook-decisions.jsonl" <<'PY'
import json, sys
lines = open(sys.argv[1]).read().splitlines()
assert len(lines) == 1, lines
d = json.loads(lines[0])
assert d["reason"] == 'rm "-rf" || peligro \\ fin', d["reason"]
PY
  # la salida estándar también es JSON válido con el motivo completo
  echo "$output" | python3 -c 'import sys,json; l=[x for x in sys.stdin.read().splitlines() if x.startswith("{")][0]; assert json.loads(l)["reason"].startswith("rm")'
}

@test "P2: el nombre de agente hostil se rechaza y no rompe el JSONL" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=true
  run bash "$SCRIPT" --agent 'a"b' --event "$EVENT"
  [ "$status" -eq 1 ]
  if [ -f "$T/output/agent-hook-decisions.jsonl" ]; then
    python3 - "$T/output/agent-hook-decisions.jsonl" <<'PY'
import json, sys
for l in open(sys.argv[1]).read().splitlines():
    json.loads(l)
PY
  fi
}

@test "P2: si el registro no se puede escribir, el modo estricto deniega" {
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false STUB_OUT='{"decision":"allow","reason":"ok","agent":"alpha"}'
  mkdir -p "$T/output/agent-hook-decisions.jsonl"   # un directorio impide abrir el registro
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  [ "$status" -eq 2 ]
}

# ── P2: plazo común ─────────────────────────────────────────────────────────

@test "P2: la consulta de capacidades de opencode tiene plazo" {
  cat > "$T/bin/opencode" <<'STUB'
#!/bin/bash
if [ "$2" = "--help" ]; then sleep 30; fi
printf '{"decision":"allow","reason":"ok","agent":"alpha"}'
STUB
  chmod +x "$T/bin/opencode"
  export SAVIA_AGENT_HOOK_FAIL_OPEN=false SAVIA_AGENT_HOOK_TIMEOUT=2
  start=$(date +%s)
  run bash "$SCRIPT" --agent alpha --event "$EVENT"
  end=$(date +%s)
  [ $(( end - start )) -lt 8 ]
}

# ── P2: grafía de la variable ───────────────────────────────────────────────

@test "P2: SAVIA_AGENT_HOOK_FAILOPEN=false (AC5) activa el modo estricto" {
  unset SAVIA_AGENT_HOOK_FAIL_OPEN
  export SAVIA_AGENT_HOOK_FAILOPEN=false
  run bash "$SCRIPT" --agent no-existe --event "$EVENT"
  [ "$status" -eq 2 ]
}

@test "P2: si las dos grafías discrepan gana la estricta" {
  export SAVIA_AGENT_HOOK_FAILOPEN=true SAVIA_AGENT_HOOK_FAIL_OPEN=false
  run bash "$SCRIPT" --agent no-existe --event "$EVENT"
  [ "$status" -eq 2 ]
}
