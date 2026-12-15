#!/bin/bash
# agent-hook-runner.sh — SE-202: semantic LLM gate for hooks
# Inspired by OpenHands agent-based hook pattern
# Ref: docs/propuestas/SE-202-agent-hooks.md
set -uo pipefail

TIMEOUT=${SAVIA_AGENT_HOOK_TIMEOUT:-30}
FAIL_OPEN=${SAVIA_AGENT_HOOK_FAIL_OPEN:-true}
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
  echo "  SAVIA_AGENT_HOOK_FAIL_OPEN  true=allow on failure (default: true)" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --agent|--event)
      # Arity check: `shift 2` with a missing value fails without consuming
      # arguments and used to spin forever (audit P2-4).
      if [[ $# -lt 2 ]]; then
        echo "ERROR: $1 requires a value" >&2
        usage
      fi
      if [[ "$1" == "--agent" ]]; then AGENT_NAME="$2"; else EVENT_JSON="$2"; fi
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

# ── Validation ──────────────────────────────────────────────────────────────

TIMESTAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
START_MS=$(date +%s%3N 2>/dev/null || echo "0")
TOOL_NAME=""
TOOL_INPUT=""
DECISION="allow"
REASON="agent_not_invoked"

# One serialized JSON object per call (audit P2-5): python3 encodes every value,
# nothing is interpolated into JSON by hand. A failed log write is reported.
_emit_decision() {
  local decision="$1"
  local reason="$2"
  local end_ms
  end_ms=$(date +%s%3N 2>/dev/null || echo "0")
  local duration_ms=$(( end_ms - START_MS ))

  local line
  line="$(python3 -c '
import json, sys
a = sys.argv
print(json.dumps({"timestamp": a[1], "agent": a[2], "tool": a[3], "decision": a[4],
                  "reason": a[5], "duration_ms": int(a[6])}, ensure_ascii=False))
' "$TIMESTAMP" "$AGENT_NAME" "$TOOL_NAME" "$decision" "$reason" "$duration_ms")" || {
    echo "ERROR: could not serialize decision" >&2
    return 1
  }
  python3 -c '
import json, sys
d = json.loads(sys.argv[1])
print(json.dumps({"decision": d["decision"], "reason": d["reason"], "agent": d["agent"],
                  "timestamp": d["timestamp"]}, ensure_ascii=False))
' "$line" || return 1

  mkdir -p "$(dirname "$LOG_FILE")" 2>/dev/null && printf '%s\n' "$line" >> "$LOG_FILE" || {
    echo "ERROR: could not write decision log $LOG_FILE" >&2
    return 1
  }
}

# Strict mode (FAIL_OPEN != true): any failure denies with exit 2.
# Permissive mode keeps the legacy behaviour (exit $2).
_fail() {  # $1 reason code, $2 message, $3 legacy exit code (open mode)
  echo "ERROR: $2" >&2
  if [[ "$FAIL_OPEN" == "true" ]]; then
    exit "${3:-1}"
  fi
  _emit_decision "deny" "$1_fail_closed" >/dev/null 2>&1 || true
  exit 2
}

if [[ -z "$AGENT_NAME" ]]; then
  echo "ERROR: --agent <name> required" >&2
  usage
fi

if [[ -z "$EVENT_JSON" ]]; then
  _fail "event_missing" "--event <JSON> required"
fi

if ! command -v python3 >/dev/null 2>&1; then
  _fail "python3_missing" "python3 is required to validate the event"
fi

# Event must be a JSON object with a tool name; input is optional.
FIELDS="$(python3 -c '
import json, sys
try:
    e = json.loads(sys.argv[1])
except ValueError:
    sys.exit(3)
if not isinstance(e, dict):
    sys.exit(4)
tool = e.get("tool", e.get("tool_name", ""))
if not isinstance(tool, str) or not tool.strip():
    sys.exit(5)
inp = e.get("input", e.get("tool_input", e.get("command", "")))
inp = inp if isinstance(inp, str) else json.dumps(inp)
print(tool.replace("\n", " "))
print(inp)
' "$EVENT_JSON" 2>/dev/null)" || {
  rc=$?
  case $rc in
    3) _fail "event_invalid_json" "--event value is not valid JSON: $EVENT_JSON" 1 ;;
    4) _fail "event_not_object" "--event must be a JSON object: $EVENT_JSON" 1 ;;
    *) _fail "event_no_tool" "--event needs a non-empty 'tool' (or 'tool_name') string" 1 ;;
  esac
}
TOOL_NAME="${FIELDS%%$'\n'*}"
TOOL_INPUT="${FIELDS#*$'\n'}"

# ── Agent invocation ─────────────────────────────────────────────────────────

AGENT_FILE="$AGENTS_DIR/${AGENT_NAME}.md"
AGENT_AVAILABLE=false
if [[ "$AGENT_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$AGENT_NAME" != *..* && -f "$AGENT_FILE" ]]; then
  AGENT_AVAILABLE=true
fi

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

# Build prompt for agent
AGENT_PROMPT="You are a security hook gate agent (SE-202).
Evaluate the following tool event and respond ONLY with JSON.

Response format: {\"decision\": \"allow\" or \"deny\", \"reason\": \"brief explanation\"}

Event JSON:
$EVENT_JSON

Tool: $TOOL_NAME
Input: $TOOL_INPUT

Rules:
- deny if the tool call looks destructive, leaks credentials, or violates security policy
- allow if the tool call is safe and within normal operation
- Keep reason under 120 characters"

# Invoke with timeout. -k: SIGKILL after a grace period if TERM is ignored (audit P2-6).
RAW_RESPONSE=""
INVOKE_EXIT=0
KILL_GRACE=5

if [[ "$INVOKE_CMD" == "opencode" ]]; then
  # `run` is non-interactive by default in OpenCode 1 (`--interactive` is opt-in) and in 2; neither knows
  # `--no-interactive`. In 2, `run` talks to the per-user background service unless `--standalone` is given,
  # which would share session, database and credentials with every other project: use a private server.
  OC_RUN_ARGS=(run)
  if timeout "$TIMEOUT" opencode run --help 2>&1 | grep -q -- '--standalone'; then OC_RUN_ARGS+=(--standalone); fi
  RAW_RESPONSE=$(timeout -k "$KILL_GRACE" "$TIMEOUT" opencode "${OC_RUN_ARGS[@]}" "$AGENT_PROMPT" 2>/dev/null) || INVOKE_EXIT=$?
elif [[ "$INVOKE_CMD" == "claude" ]]; then
  RAW_RESPONSE=$(timeout -k "$KILL_GRACE" "$TIMEOUT" claude -p "$AGENT_PROMPT" 2>/dev/null) || INVOKE_EXIT=$?
fi

_finish_fail() {  # $1 reason code
  if [[ "$FAIL_OPEN" == "true" ]]; then
    _emit_decision "allow" "$1_fail_open"
    exit 0
  fi
  _emit_decision "deny" "$1_fail_closed" || true
  exit 2
}

# Timeout or error. In strict mode ANY non-zero exit denies, even with partial output.
if [[ $INVOKE_EXIT -eq 124 || $INVOKE_EXIT -eq 137 ]] || [[ $INVOKE_EXIT -ne 0 && -z "$RAW_RESPONSE" ]]; then
  echo "WARN: agent '$AGENT_NAME' timed out or failed (exit $INVOKE_EXIT), FAIL_OPEN=$FAIL_OPEN" >&2
  _finish_fail "agent_timeout"
fi
if [[ $INVOKE_EXIT -ne 0 && "$FAIL_OPEN" != "true" ]]; then
  echo "WARN: agent '$AGENT_NAME' failed (exit $INVOKE_EXIT) with partial output, FAIL_OPEN=false" >&2
  _finish_fail "agent_error"
fi

# Parse the verdict: exactly one JSON object with decision in {allow, deny}.
# Exit codes: 0 valid; 7 no/invalid verdict (the legacy keyword fallback applies only when FAIL_OPEN=true).
PARSED=""
PARSE_RC=0
if command -v python3 >/dev/null 2>&1; then
  PARSED=$(python3 -c '
import json, re, sys

raw = sys.argv[1].strip()
strict = sys.argv[2] != "true"
obj = None
if strict:
    # Strict: the whole response must be the verdict object (optionally in one code fence).
    m = re.fullmatch(r"```(?:json)?\s*(.*?)\s*```", raw, re.DOTALL)
    if m:
        raw = m.group(1)
try:
    cand = json.loads(raw)
    if isinstance(cand, dict):
        obj = cand
except ValueError:
    ms = [] if strict else re.findall(r"\{[^{}]*\"decision\"[^{}]*\}", raw, re.DOTALL)
    if len(ms) == 1:
        try:
            cand = json.loads(ms[0])
            if isinstance(cand, dict):
                obj = cand
        except ValueError:
            pass
if obj is None or not isinstance(obj.get("decision"), str) or obj["decision"] not in ("allow", "deny"):
    sys.exit(7)
reason = obj.get("reason", "agent_response")
reason = reason if isinstance(reason, str) else "agent_response"
reason = " ".join(reason.split())[:200]
print(obj["decision"])
print(reason)
' "$RAW_RESPONSE" "$FAIL_OPEN" 2>/dev/null) || PARSE_RC=$?
else
  PARSE_RC=7
fi

if [[ $PARSE_RC -eq 0 ]]; then
  DECISION="${PARSED%%$'\n'*}"
  REASON="${PARSED#*$'\n'}"
elif [[ "$FAIL_OPEN" != "true" ]]; then
  echo "WARN: agent '$AGENT_NAME' returned no valid verdict, FAIL_OPEN=false → deny" >&2
  _emit_decision "deny" "agent_invalid_response_fail_closed" || true
  exit 2
else
  # Permissive legacy fallback: keyword scan.
  if echo "$RAW_RESPONSE" | grep -qiw 'deny'; then
    DECISION="deny"
    REASON="agent_denied"
  else
    DECISION="allow"
    REASON="agent_allowed"
  fi
fi

# Emit and exit. A log failure never turns a strict allow into success.
if ! _emit_decision "$DECISION" "$REASON"; then
  if [[ "$FAIL_OPEN" != "true" ]]; then
    exit 2
  fi
fi

if [[ "$DECISION" == "deny" ]]; then
  exit 2
else
  exit 0
fi
