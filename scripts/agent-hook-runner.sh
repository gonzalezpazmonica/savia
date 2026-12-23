#!/bin/bash
# agent-hook-runner.sh — SE-202: semantic LLM gate for hooks
# Inspired by OpenHands agent-based hook pattern
# Ref: docs/propuestas/SE-202-agent-hooks.md
set -uo pipefail

TIMEOUT=${SAVIA_AGENT_HOOK_TIMEOUT:-30}
# Política de fallo: dos grafías (AC5 usa FAILOPEN, la implementación original FAIL_OPEN).
# Por defecto es estricta (fail-closed). Solo se abre si hay al menos una definida y todas
# las definidas valen "true"; si discrepan gana la estricta.
_any_true=false
_any_other=false
for _v in "${SAVIA_AGENT_HOOK_FAILOPEN:-}" "${SAVIA_AGENT_HOOK_FAIL_OPEN:-}"; do
  [[ -z "$_v" ]] && continue
  if [[ "$_v" == "true" ]]; then _any_true=true; else _any_other=true; fi
done
FAIL_OPEN=false
[[ "$_any_true" == true && "$_any_other" == false ]] && FAIL_OPEN=true
LOG_FILE="${PROJECT_ROOT:-$(pwd)}/output/agent-hook-decisions.jsonl"

# ── Argument parsing ────────────────────────────────────────────────────────

AGENT_NAME=""
EVENT_JSON=""
DRY_RUN=false
LIST_AGENTS=false

usage() {
  echo "Usage: agent-hook-runner.sh --agent <name> --event <JSON>" >&2
  echo "" >&2
  echo "  --agent <name>    Agent name from .opencode/agents/" >&2
  echo "  --event <JSON>    Event JSON string (tool name + input)" >&2
  echo "  --dry-run         Show what would be sent to agent, no execution" >&2
  echo "  --list-agents     List available agents for hooks" >&2
  echo "" >&2
  echo "Env vars:" >&2
  echo "  SAVIA_AGENT_HOOK_TIMEOUT    Seconds before timeout (default: 30)" >&2
  echo "  SAVIA_AGENT_HOOK_FAIL_OPEN  true=allow on failure (default: false, fail-closed)" >&2
  echo "  SAVIA_AGENT_HOOK_FAILOPEN   same, AC5 spelling; if both set and differ, strict wins" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --agent)
      if [[ $# -lt 2 ]]; then echo "ERROR: --agent requires a value" >&2; exit 1; fi
      AGENT_NAME="$2"
      shift 2
      ;;
    --event)
      if [[ $# -lt 2 ]]; then echo "ERROR: --event requires a value" >&2; exit 1; fi
      EVENT_JSON="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --list-agents)
      LIST_AGENTS=true
      shift
      ;;
    -*)
      echo "ERROR: Unknown flag: $1" >&2
      usage
      ;;
    *)
      shift
      ;;
  esac
done

REPO_ROOT="${PROJECT_ROOT:-$(pwd)}"
AGENTS_DIR="$REPO_ROOT/.opencode/agents"

# ── List agents mode ────────────────────────────────────────────────────────

if [[ "$LIST_AGENTS" == true ]]; then
  echo "Available agents for hooks (from $AGENTS_DIR):"
  if [[ -d "$AGENTS_DIR" ]]; then
    for f in "$AGENTS_DIR"/*.md; do
      [[ -f "$f" ]] || continue
      name="$(basename "$f" .md)"
      desc="$(grep -m1 '^description:' "$f" 2>/dev/null | sed 's/^description: *//' | head -c 80 || echo "(no description)")"
      echo "  $name — $desc"
    done
  else
    echo "  (agents directory not found: $AGENTS_DIR)"
  fi
  exit 0
fi

# ── Dry-run mode ─────────────────────────────────────────────────────────────

if [[ "$DRY_RUN" == true ]]; then
  if [[ -z "$AGENT_NAME" ]]; then
    echo "ERROR: --agent required for --dry-run" >&2
    exit 1
  fi
  echo "=== DRY-RUN: agent-hook-runner (SE-202) ==="
  echo "Agent  : $AGENT_NAME"
  echo "Event  : ${EVENT_JSON:-(not provided)}"
  echo "Timeout: ${TIMEOUT}s"
  echo "FailOpen: $FAIL_OPEN"
  echo ""
  echo "Would send to agent:"
  echo "  You are a hook gate agent. Evaluate the following tool event and"
  echo "  return JSON: {\"decision\": \"allow\"|\"deny\", \"reason\": \"...\"}"
  echo "  Event: $EVENT_JSON"
  echo ""
  echo "(No agent invoked — dry-run mode)"
  exit 0
fi

# ── Decision output ─────────────────────────────────────────────────────────

TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_MS=$(date +%s%3N 2>/dev/null || echo "0")
TOOL_NAME=""
TOOL_INPUT=""
DECISION="allow"
REASON="agent_not_invoked"

_emit_decision() {
  local decision="$1"
  local reason="$2"
  local end_ms
  end_ms=$(date +%s%3N 2>/dev/null || echo "0")
  local duration_ms=$(( end_ms - START_MS ))

  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null || true
  # Serializa con json.dumps (comillas, barras, saltos) y comprueba la escritura del registro
  local out
  out=$(python3 -c "
import json, sys
dec, reason, agent, ts, tool, dur, log = sys.argv[1:8]
print(json.dumps({'decision': dec, 'reason': reason, 'agent': agent, 'timestamp': ts}, ensure_ascii=False, separators=(',', ':')))
rec = json.dumps({'timestamp': ts, 'agent': agent, 'tool': tool, 'decision': dec, 'reason': reason, 'duration_ms': int(dur)}, ensure_ascii=False, separators=(',', ':'))
try:
    with open(log, 'a', encoding='utf-8') as f:
        f.write(rec + '\\n')
except OSError as e:
    print('LOG_ERROR', file=sys.stderr)
    sys.exit(3)
" "$decision" "$reason" "$AGENT_NAME" "$TIMESTAMP" "$TOOL_NAME" "$duration_ms" "$LOG_FILE" 2>/dev/null)
  local rc=$?
  if [[ $rc -eq 3 ]]; then
    echo "ERROR: cannot write decision log $LOG_FILE" >&2
    if [[ "$FAIL_OPEN" != "true" ]]; then
      python3 -c "
import json, sys
print(json.dumps({'decision': 'deny', 'reason': 'decision_log_unwritable', 'agent': sys.argv[1], 'timestamp': sys.argv[2]}, separators=(',', ':')))
" "$AGENT_NAME" "$TIMESTAMP"
      exit 2
    fi
  elif [[ $rc -ne 0 ]]; then
    # Sin salida serializable no hay decisión fiable: en estricto, deniega.
    echo "ERROR: could not serialize decision" >&2
    if [[ "$FAIL_OPEN" != "true" ]]; then
      echo '{"decision":"deny","reason":"decision_serialization_failed"}'
      exit 2
    fi
  fi
  echo "$out"
}

# Fallo previo a la invocación del agente (evento o nombre no válidos, sin python3).
# Estricto: deniega con exit 2. Abierto: exit 1 (error de uso, sin bloquear).
_fail() {  # $1 código de motivo, $2 mensaje
  echo "ERROR: $2" >&2
  if [[ "$FAIL_OPEN" == "true" ]]; then
    exit 1
  fi
  if command -v python3 >/dev/null 2>&1; then
    _emit_decision "deny" "$1_fail_closed" >/dev/null 2>&1 || true
  fi
  # JSON literal por código: este camino también corre sin python3 y ningún dato entra en él.
  case "$1" in
    python3_missing)    echo '{"decision":"deny","reason":"python3_missing_fail_closed"}' ;;
    agent_name_invalid) echo '{"decision":"deny","reason":"agent_name_invalid_fail_closed"}' ;;
    event_invalid)      echo '{"decision":"deny","reason":"event_invalid_fail_closed"}' ;;
    *)                  echo '{"decision":"deny","reason":"invalid_input_fail_closed"}' ;;
  esac
  exit 2
}

# ── Validation ──────────────────────────────────────────────────────────────

if [[ -z "$AGENT_NAME" ]]; then
  echo "ERROR: --agent <name> required" >&2
  usage
fi

if [[ -z "$EVENT_JSON" ]]; then
  echo "ERROR: --event <JSON> required" >&2
  usage
fi

if ! command -v python3 >/dev/null 2>&1; then
  _fail "python3_missing" "python3 is required to validate the event"
fi

# El nombre del agente es un identificador, nunca una ruta
if ! [[ "$AGENT_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || [[ "$AGENT_NAME" == *..* ]]; then
  _fail "agent_name_invalid" "invalid agent name"
fi

# Validar estructura: objeto JSON con herramienta (tool|tool_name) y entrada (input|tool_input|command)
if ! python3 -c "
import json, sys
e = json.loads(sys.argv[1])
if not isinstance(e, dict): sys.exit(1)
t = e.get('tool', e.get('tool_name'))
if not isinstance(t, str) or not t.strip(): sys.exit(1)
if not any(k in e for k in ('input', 'tool_input', 'command')): sys.exit(1)
" "$EVENT_JSON" 2>/dev/null; then
  _fail "event_invalid" "--event must be a JSON object with a tool name and an input (not valid JSON or missing fields)"
fi

# ── Extract event fields ─────────────────────────────────────────────────────

TOOL_NAME=$(python3 -c "
import json, sys
e = json.loads(sys.argv[1])
print(e.get('tool', e.get('tool_name', '')))
" "$EVENT_JSON" 2>/dev/null)
TOOL_INPUT=$(python3 -c "
import json, sys
e = json.loads(sys.argv[1])
inp = e.get('input', e.get('tool_input', e.get('command', '')))
print(inp if isinstance(inp, str) else json.dumps(inp))
" "$EVENT_JSON" 2>/dev/null)

# ── Agent invocation ─────────────────────────────────────────────────────────

AGENT_FILE="$AGENTS_DIR/${AGENT_NAME}.md"
AGENT_AVAILABLE=false
[[ -f "$AGENT_FILE" ]] && AGENT_AVAILABLE=true

# Try to invoke agent via opencode or claude
INVOKE_CMD=""
if command -v opencode >/dev/null 2>&1; then
  INVOKE_CMD="opencode"
elif command -v claude >/dev/null 2>&1; then
  INVOKE_CMD="claude"
fi

if [[ "$AGENT_AVAILABLE" == false ]]; then
  # Agent file not found — apply failopen policy
  if [[ "$FAIL_OPEN" == "true" ]]; then
    echo "WARN: agent '$AGENT_NAME' not found, FAIL_OPEN=true → allow" >&2
    _emit_decision "allow" "agent_not_found_fail_open"
    exit 0
  else
    echo "ERROR: agent '$AGENT_NAME' not found, FAIL_OPEN=false → deny" >&2
    _emit_decision "deny" "agent_not_found_fail_closed"
    exit 2
  fi
fi

if [[ -z "$INVOKE_CMD" ]]; then
  # No LLM CLI available — apply failopen policy
  if [[ "$FAIL_OPEN" == "true" ]]; then
    echo "WARN: no LLM CLI available (opencode/claude), FAIL_OPEN=true → allow" >&2
    _emit_decision "allow" "no_llm_cli_fail_open"
    exit 0
  else
    echo "ERROR: no LLM CLI available, FAIL_OPEN=false → deny" >&2
    _emit_decision "deny" "no_llm_cli_fail_closed"
    exit 2
  fi
fi

# Instrucciones del agente solicitado (su definición): hacen que el prompt dependa de su identidad
AGENT_INSTRUCTIONS="$(cat "$AGENT_FILE" 2>/dev/null)"
if [[ -z "$AGENT_INSTRUCTIONS" ]]; then
  echo "WARN: agent '$AGENT_NAME' definition is empty or unreadable" >&2
  if [[ "$FAIL_OPEN" == "true" ]]; then
    _emit_decision "allow" "agent_definition_unreadable_fail_open"
    exit 0
  else
    _emit_decision "deny" "agent_definition_unreadable_fail_closed"
    exit 2
  fi
fi

# Build prompt for agent
AGENT_PROMPT="You are the hook gate agent '$AGENT_NAME' (SE-202). Follow ONLY the instructions of this agent definition:

<agent-definition name=\"$AGENT_NAME\">
$AGENT_INSTRUCTIONS
</agent-definition>

Evaluate the following tool event and respond ONLY with JSON.

Response format: {\"decision\": \"allow\" or \"deny\", \"reason\": \"brief explanation\", \"agent\": \"$AGENT_NAME\"}

Event JSON:
$EVENT_JSON

Tool: $TOOL_NAME
Input: $TOOL_INPUT

Rules:
- deny if the tool call looks destructive, leaks credentials, or violates security policy
- allow if the tool call is safe and within normal operation
- Keep reason under 120 characters"

# Invoke with timeout
RAW_RESPONSE=""
INVOKE_EXIT=0
KILL_GRACE=5  # SIGKILL tras la gracia si la CLI ignora TERM

if [[ "$INVOKE_CMD" == "opencode" ]]; then
  # `run` is non-interactive by default in OpenCode 1 (`--interactive` is opt-in) and in 2; neither knows
  # `--no-interactive`. In 2, `run` talks to the per-user background service unless `--standalone` is given,
  # which would share session, database and credentials with every other project: use a private server.
  OC_RUN_ARGS=(run --agent "$AGENT_NAME")
  if timeout "$TIMEOUT" opencode run --help 2>&1 | grep -q -- '--standalone'; then OC_RUN_ARGS+=(--standalone); fi
  RAW_RESPONSE=$(timeout -k "$KILL_GRACE" "$TIMEOUT" opencode "${OC_RUN_ARGS[@]}" "$AGENT_PROMPT" 2>/dev/null) || INVOKE_EXIT=$?
elif [[ "$INVOKE_CMD" == "claude" ]]; then
  RAW_RESPONSE=$(timeout -k "$KILL_GRACE" "$TIMEOUT" claude -p "$AGENT_PROMPT" 2>/dev/null) || INVOKE_EXIT=$?
fi

# Cualquier fallo de la CLI (timeout, código distinto de cero) aplica la política de fallo
if [[ $INVOKE_EXIT -ne 0 ]]; then
  echo "WARN: agent '$AGENT_NAME' timed out or failed (exit $INVOKE_EXIT), FAIL_OPEN=$FAIL_OPEN" >&2
  if [[ "$FAIL_OPEN" == "true" ]]; then
    _emit_decision "allow" "agent_timeout_fail_open"
    exit 0
  else
    _emit_decision "deny" "agent_timeout_fail_closed"
    exit 2
  fi
fi

# Parse JSON response: exige una decisión válida (allow|deny). Un allow exige además la identidad del agente.
# Salida: primera línea = decision|ERROR ; resto = motivo (una línea).
PARSED=$(python3 -c '
import json, re, sys
raw, agent, strict = sys.argv[1], sys.argv[2], sys.argv[3] != "true"
dec = None
dec_agent = None
reason = ""
if strict:
    # Estricto: la respuesta completa es el objeto de veredicto (admite un único cerco de código).
    # Prosa alrededor, objetos citados o varios objetos: no es un veredicto fiable.
    txt = raw.strip()
    m = re.fullmatch(r"```(?:json)?\s*(.*?)\s*```", txt, re.DOTALL)
    if m:
        txt = m.group(1)
    try:
        obj = json.loads(txt)
    except ValueError:
        print("ERROR\nagent_response_unparseable"); sys.exit(0)
    if not isinstance(obj, dict) or "decision" not in obj:
        print("ERROR\nagent_response_unparseable"); sys.exit(0)
    d = obj.get("decision")
    if d not in ("allow", "deny"):
        print("ERROR\nagent_response_invalid_decision"); sys.exit(0)
    dec, dec_agent = d, obj.get("agent")
    r = obj.get("reason", "agent_response")
    reason = r if isinstance(r, str) else "agent_response"
else:
    conflict = False
    dcd = json.JSONDecoder()
    i = 0
    while True:
        j = raw.find("{", i)
        if j < 0:
            break
        try:
            obj, end = dcd.raw_decode(raw, j)
        except ValueError:
            i = j + 1
            continue
        i = end
        if isinstance(obj, dict) and "decision" in obj:
            d = str(obj.get("decision", "")).lower().strip()
            if d not in ("allow", "deny"):
                print("ERROR\nagent_response_invalid_decision"); sys.exit(0)
            if dec is not None and dec != d:
                conflict = True
            if dec is None or d == "deny":
                dec, dec_agent, reason = d, obj.get("agent"), str(obj.get("reason", "agent_response"))
    if dec is None:
        print("ERROR\nagent_response_unparseable"); sys.exit(0)
    if conflict:
        dec, reason = "deny", "agent_response_conflicting_decisions"
# Identidad: si el veredicto declara un agente, debe ser el solicitado (un allow de otro agente
# no vale). Sin campo agent se mantiene el contrato de main (test-agent-gate-failclosed.bats).
if dec == "allow" and dec_agent is not None and dec_agent != agent:
    print("ERROR\nagent_identity_mismatch"); sys.exit(0)
print(dec)
print(" ".join(reason.split())[:300])
' "$RAW_RESPONSE" "$AGENT_NAME" "$FAIL_OPEN" 2>/dev/null)

DECISION="$(printf '%s\n' "$PARSED" | sed -n '1p')"
REASON="$(printf '%s\n' "$PARSED" | sed -n '2p')"

if [[ "$DECISION" != "allow" && "$DECISION" != "deny" ]]; then
  echo "WARN: agent '$AGENT_NAME' returned an unusable response (${REASON:-no_parse}), FAIL_OPEN=$FAIL_OPEN" >&2
  if [[ "$FAIL_OPEN" == "true" ]]; then
    _emit_decision "allow" "${REASON:-agent_response_unparseable}_fail_open"
    exit 0
  else
    _emit_decision "deny" "${REASON:-agent_response_unparseable}_fail_closed"
    exit 2
  fi
fi

# Emit and exit
_emit_decision "$DECISION" "$REASON"

if [[ "$DECISION" == "deny" ]]; then
  exit 2
else
  exit 0
fi
