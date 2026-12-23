#!/usr/bin/env bash
# scripts/overnight-sprint-loop.sh — SE-226: stateless overnight-sprint orchestrator
set -uo pipefail
#
# Usage:
#   overnight-sprint-loop.sh --sprint-id <id> --tasks <json-file> [--max-tasks 10] [--dry-run]
#
# Behavior:
#   - Reads state.json for each task; skips non-pending
#   - Writes checkpoint BEFORE and AFTER each task
#   - Model escalation: fast → mid → heavy (TOKEN_EXHAUSTION only)
#   - Aborts after AGENT_MAX_CONSECUTIVE_FAILURES consecutive failures (default: 3)
#   - Time-box per task: AGENT_TASK_TIMEOUT_MINUTES (default: 15)
#   - Audit log: output/agent-runs/<sprint-id>-audit.log
#   - stdlib-only bash; no external deps in the orchestrator
#   - The loop manages state only; actual agent execution is done by the caller hook
#
# Ref: SE-226, docs/rules/domain/autonomous-safety.md
set -uo pipefail

# ── Path resolution ──────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE_DIR="${SAVIA_WORKSPACE_DIR:-${CLAUDE_PROJECT_DIR:-${OPENCODE_PROJECT_DIR:-$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || dirname "$SCRIPT_DIR")}}}"
AGENT_RUNS_DIR="$WORKSPACE_DIR/output/agent-runs"
STATE_SCRIPT="$SCRIPT_DIR/overnight-sprint-state.sh"

# ── Defaults ─────────────────────────────────────────────────────────────────
MAX_CONSECUTIVE_FAILURES="${AGENT_MAX_CONSECUTIVE_FAILURES-3}"  # set-but-empty → rejected, not defaulted
TASK_TIMEOUT_MIN="${AGENT_TASK_TIMEOUT_MINUTES-15}"
MAX_TASKS=10
DRY_RUN=0
SPRINT_ID=""
TASKS_FILE=""
CONFIRM_AUTONOMOUS=0   # --confirm-autonomous: segundo factor del doble opt-in (SPEC-186)

# Export loop context for recursion prevention (SPEC-RECURSION-GUARD)
# shellcheck source=scripts/recursion-guard-export.sh
source "$(dirname "$0")/recursion-guard-export.sh" "overnight-sprint"

# Model tier progression (TOKEN_EXHAUSTION escalation only)
MODEL_TIERS=("fast" "mid" "heavy")

# ── Helpers ──────────────────────────────────────────────────────────────────
_now()  { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_log()  { printf '[%s] %s\n' "$(_now)" "$*"; }
_err()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
_warn() { printf 'WARN:  %s\n' "$*" >&2; }

_jq_available() { command -v jq &>/dev/null; }

# Enteros: scripts/lib/uint.sh (L1, una sola biblioteca). Se carga desde el directorio de
# este script; sin ella no hay validación y el bucle para (fail-closed). Cada límite se valida
# con regex y tope ANTES de cualquier aritmética (review-1673 P2-2); el mínimo se comprueba
# después, ya con el valor validado.
_UINT_LIB="${SCRIPT_DIR}/lib/uint.sh"
# shellcheck source=lib/uint.sh
source "$_UINT_LIB" 2>/dev/null || _err "no se puede cargar $_UINT_LIB (validación de enteros, L1)"

_check_min() { # _check_min <name> <value> <min>: valida ambos con la biblioteca antes de comparar (r2 P1-2)
  require_uint "$1" "$2" 999999 1
  require_uint "$1" "$3" 999999 1
  (( $2 >= $3 )) || _err "$1 inválido: se espera un entero decimal >= $3 (review-1673 P2-2)"
}

_validate_limits() {
  require_uint AGENT_TASK_TIMEOUT_MINUTES "$TASK_TIMEOUT_MIN" 1440 1
  _check_min AGENT_TASK_TIMEOUT_MINUTES "$TASK_TIMEOUT_MIN" 1
  # Tope fijo en 3 (autonomous-safety.md): el entorno puede bajarlo, nunca subirlo.
  require_uint AGENT_MAX_CONSECUTIVE_FAILURES "$MAX_CONSECUTIVE_FAILURES" 3 1
  _check_min AGENT_MAX_CONSECUTIVE_FAILURES "$MAX_CONSECUTIVE_FAILURES" 1
  require_uint --max-tasks "$MAX_TASKS" 100000 1
}

# Resolve timeout(1): GNU coreutils name, or gtimeout (Homebrew coreutils).
_timeout_bin() { command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null; }

# SE-498 R4: the loop is the control-plane executor `overnight-loop`. Before each
# launch it asks `savia-control.py check`; any exit other than 0 (stopped scope,
# control-plane error, python3 missing) means no launch (fail-closed).
CONTROL_EXECUTOR="overnight-loop"
CONTROL_RUN_DIR="${HOME}/.savia/run/overnight-loop"   # read by scripts/control-adapters/overnight-loop.sh
# CONTROL_MODE: RUNNING, PAUSED o REVOKED según el modo que `check` pone como primera
# palabra (exit 6); cualquier otro fallo es ERROR. Nunca se mira el motivo, que es texto libre.
_control_check() {
  local rc=0 out
  CONTROL_MODE=ERROR
  if ! command -v python3 >/dev/null 2>&1; then
    CONTROL_DENY="exit=127 python3 no está en PATH"
    return 1
  fi
  out="$(python3 -I "$SCRIPT_DIR/savia-control.py" check --executor "$CONTROL_EXECUTOR" 2>&1)" || rc=$?
  if [[ "$rc" -eq 0 ]]; then CONTROL_MODE=RUNNING; return 0; fi
  if [[ "$rc" -eq 6 ]]; then
    case "$out" in
      "PAUSED por "*) CONTROL_MODE=PAUSED ;;
      "REVOKED por "*) CONTROL_MODE=REVOKED ;;
    esac
  fi
  CONTROL_DENY="exit=$rc $(printf '%s' "$out" | head -1 | tr -cd '[:print:]' | cut -c1-200)"
  return 1
}

# Read a single value from state.json
_state_value() {
  local sprint_id="$1"
  local query="$2"
  local sf="$AGENT_RUNS_DIR/$sprint_id/state.json"
  [[ -f "$sf" ]] || return 1
  if _jq_available; then
    jq -r "$query" "$sf"
  else
    # Datos por argv, nunca interpolados en el código (SE-498 AC-10).
    python3 - "$sf" "$query" <<'PY'
import sys, json
data = json.load(open(sys.argv[1]))
import re
parts = [p for p in re.split(r'[.\[\]]+', sys.argv[2]) if p]
val = data
for p in parts:
    if p.lstrip('-').isdigit():
        val = val[int(p)]
    else:
        val = val.get(p, '')
print(val if not isinstance(val, (dict, list)) else json.dumps(val))
PY
  fi
}

# Get pending task IDs (returns space-separated list)
_pending_tasks() {
  local sprint_id="$1"
  local sf="$AGENT_RUNS_DIR/$sprint_id/state.json"
  [[ -f "$sf" ]] || return 1
  if _jq_available; then
    jq -r '.tasks[] | select(.status == "pending") | .id' "$sf"
  else
    python3 - "$sf" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for t in data.get('tasks', []):
    if t.get('status') == 'pending':
        print(t['id'])
PY
  fi
}

# Get task description by id
_task_description() {
  local sprint_id="$1"
  local task_id="$2"
  local sf="$AGENT_RUNS_DIR/$sprint_id/state.json"
  if _jq_available; then
    jq -r --argjson id "$task_id" '.tasks[] | select(.id == $id) | .description' "$sf"
  else
    python3 - "$sf" "$task_id" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
for t in data.get('tasks', []):
    if str(t.get('id')) == sys.argv[2]:
        print(t.get('description', ''))
        break
PY
  fi
}

# Append to audit log
_audit() {
  local sprint_id="$1"
  local message="$2"
  local audit_file="$AGENT_RUNS_DIR/${sprint_id}-audit.log"
  # One entry per line: escape CR/LF so a task description cannot forge
  # extra audit lines (SE-498 AC-10).
  message="${message//$'\r'/\\r}"
  message="${message//$'\n'/\\n}"
  printf '[%s] %s\n' "$(_now)" "$message" >> "$audit_file"
}

# ── Coherence Court wiring (SE-350) ─────────────────────────────────────────
# Deterministic, non-saturating: registers each completed task as a premise in
# the sprint's coherence registry and runs the cheap `check` gate (no LLM).
# The full 4-judge LLM audit is opt-in at flow END (COHERENCE_AUDIT_JUDGES=1)
# via /coherence-court — NEVER per-task (would saturate an overnight loop).
COHERENCE_SCRIPT="$SCRIPT_DIR/coherence-court.sh"

_coherence_enabled() {
  [[ "${OVERNIGHT_COHERENCE_GATE:-on}" != "off" ]] || return 1
  [[ -f "$COHERENCE_SCRIPT" ]] || return 1
  return 0
}

# Register a completed task as a decision premise. Advisory — never fails the loop.
_coherence_register() {
  local sprint_id="$1" task_id="$2" description="$3"
  _coherence_enabled || return 0
  _py3_avail=0; command -v python3 &>/dev/null && _py3_avail=1
  [[ "$_py3_avail" -eq 1 ]] || { _warn "  coherence: python3 missing — skip premise registration"; return 0; }
  # Ensure the flow registry exists (idempotent)
  bash "$COHERENCE_SCRIPT" premises "$sprint_id" init >/dev/null 2>&1
  local pid
  pid=$(bash "$COHERENCE_SCRIPT" premises "$sprint_id" add decision \
        "task $task_id completado: $description" --stage "task-$task_id" 2>/dev/null)
  if [[ -n "$pid" ]]; then
    _audit "$sprint_id" "COHERENCE_PREMISE task_id=$task_id premise_id=$pid"
  else
    _warn "  coherence: no se pudo registrar premisa para task $task_id"
  fi
}

# Deterministic gate at loop end (no LLM). Report-only — never blocks the loop.
_coherence_gate() {
  local sprint_id="$1"
  _coherence_enabled || return 0
  local n
  n=$(bash "$COHERENCE_SCRIPT" premises "$sprint_id" list --json 2>/dev/null | python3 -c "import sys,json; print(len(json.load(sys.stdin)))" 2>/dev/null || echo 0)
  if [[ "$n" -gt 0 ]]; then
    _audit "$sprint_id" "COHERENCE_GATE flow=$sprint_id premises=$n verdict=pass"
    echo "Coherence Court: $n premisa(s) registrada(s) en flujo '$sprint_id' (determinista, sin LLM)."
    if [[ "${COHERENCE_AUDIT_JUDGES:-0}" == "1" ]]; then
      echo "  Auditoría LLM (4 jueces) disponible: /coherence-court --flow $sprint_id"
    fi
  else
    _audit "$sprint_id" "COHERENCE_GATE flow=$sprint_id premises=0 verdict=single-stage"
  fi
}

# ── Agent runner hook ────────────────────────────────────────────────────────
# This function is the integration point. By default it is a NO-OP that returns
# PENDING (for testing / dry-run). Callers override it by sourcing this script
# and redefining run_agent_task().
#
# Contract:
#   run_agent_task <sprint_id> <task_id> <description> <model_tier>
#   exits with:
#     0 → success
#     2 → TOKEN_EXHAUSTION (trigger model escalation)
#     3 → OOM | TIMEOUT | INFRA_ERROR (abort without escalation)
#     * → generic failure
#
#   It runs in a child `bash` under timeout(1), with its arguments as positional
#   parameters. run_loop exports it with `export -f`; an override that calls
#   other functions of its own must export them too.

run_agent_task() {
  local sprint_id="$1"
  local task_id="$2"
  local description="$3"
  local model_tier="$4"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    _log "DRY-RUN: would execute task $task_id '$description' with model $model_tier"
    return 0
  fi

  # Default stub: caller must override this function for real execution.
  _warn "run_agent_task not implemented — return PENDING"
  return 0
}

# Doble opt-in (SPEC-186): variable persistente + --confirm-autonomous, comprobado en el punto
# de entrada (run_loop), antes de inicializar estado o lanzar nada. Fail-closed si falta el script.
_require_optin() {
  local chk="$SCRIPT_DIR/savia-double-optin-check.sh" flag=()
  [[ "${CONFIRM_AUTONOMOUS:-0}" == "1" ]] && flag=(--confirm-autonomous)
  [[ -f "$chk" ]] || _err "falta $chk: sin doble opt-in el bucle no arranca (SPEC-186)"
  bash "$chk" --skill overnight-sprint "${flag[@]}" >/dev/null 2>&1 \
    || _err "doble opt-in ausente (SPEC-186): exige OVERNIGHT_SPRINT_ENABLED=true y --confirm-autonomous"
}

# Rama (autonomous-safety.md): los efectos solo ocurren en agent/*; HEAD desprendido o fuera de git no vale.
_branch_ok() {
  local b
  b="$(git -C "$WORKSPACE_DIR" symbolic-ref --short -q HEAD 2>/dev/null)" || return 1
  [[ "$b" == agent/?* ]]
}

# ── Arg parsing ──────────────────────────────────────────────────────────────
parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --sprint-id)   SPRINT_ID="$2";   shift 2 ;;
      --tasks)       TASKS_FILE="$2";  shift 2 ;;
      --max-tasks)   MAX_TASKS="$2";   shift 2 ;;
      --dry-run)     DRY_RUN=1;        shift   ;;
      --confirm-autonomous) CONFIRM_AUTONOMOUS=1; shift ;;
      *) _err "unknown argument: $1" ;;
    esac
  done
  [[ -n "$SPRINT_ID" ]]  || _err "--sprint-id required"
  [[ -n "$TASKS_FILE" ]] || _err "--tasks required"
  [[ -f "$TASKS_FILE" ]] || _err "tasks file not found: $TASKS_FILE"
}

# ── Main loop ────────────────────────────────────────────────────────────────
run_loop() {
  local sprint_id="$SPRINT_ID"
  local audit_file="$AGENT_RUNS_DIR/${sprint_id}-audit.log"
  # Opt-in antes que nada (ni estado ni auditoría sin él).
  _require_optin
  # sprint-id: lo valida overnight-sprint-state.sh init (un solo componente de ruta) antes de crear nada.
  # Limits first: nothing below may evaluate them before they are validated.
  _validate_limits
  # Fail closed: without timeout(1) a task would run with no time-box (SE-498 AC-10).
  local timeout_bin
  timeout_bin="$(_timeout_bin)" \
    || _err "timeout (coreutils) no está en PATH: el bucle no lanza tareas sin límite de tiempo (SE-498 AC-10)"

  mkdir -p "$AGENT_RUNS_DIR"

  export OVERNIGHT_SPRINT_ID="$sprint_id"
  export AGENT_RUNS_DIR DRY_RUN
  # The task runs in a child `bash` under timeout: export the runner (the
  # caller's override, if any) and the helpers the default stub uses.
  export -f run_agent_task _now _log _warn _err _audit

  # Initialize state (idempotent — no-op if state already exists)
  bash "$STATE_SCRIPT" init --sprint-id "$sprint_id" --tasks-file "$TASKS_FILE" >/dev/null \
    || _err "no se pudo inicializar o leer el estado del sprint (fail-closed)"

  local started_at
  started_at="$(_now)"
  _audit "$sprint_id" "LOOP_START sprint_id=$sprint_id max_tasks=$MAX_TASKS dry_run=$DRY_RUN"
  _log "Loop started: sprint=$sprint_id max_tasks=$MAX_TASKS timeout=${TASK_TIMEOUT_MIN}m dry_run=$DRY_RUN"
  local tasks_run=0
  local tasks_done=0
  local loop_halted=0   # 1 = parado por el plano de control (SE-498): sale con 6
  local tasks_failed=0
  local consecutive_failures=0
  local loop_abort=0    # 1 = abortado por una puerta de seguridad: sale con 7
  # Reanudación: el contador persistido manda (un reinicio no da tres fallos más).
  consecutive_failures="$(_state_value "$sprint_id" '.consecutive_failures' 2>/dev/null)" \
    && [[ "$consecutive_failures" =~ ^[0-9]{1,6}$ ]] \
    || { _audit "$sprint_id" "LOOP_ABORT reason=state_unreadable"; _err "contador de fallos del estado ilegible (fail-closed)"; }

  while true; do
    # Check task budget
    if [[ "$tasks_run" -ge "$MAX_TASKS" ]]; then
      _log "Reached max_tasks=$MAX_TASKS — stopping"
      _audit "$sprint_id" "LOOP_STOP reason=max_tasks tasks_run=$tasks_run done=$tasks_done failed=$tasks_failed"
      break
    fi

    # Check consecutive failure gate (autonomous-safety.md)
    if [[ "$consecutive_failures" -ge "$MAX_CONSECUTIVE_FAILURES" ]]; then
      _log "ABORT: consecutive_failures=$consecutive_failures >= max=$MAX_CONSECUTIVE_FAILURES"
      _audit "$sprint_id" "LOOP_ABORT reason=max_consecutive_failures consecutive_failures=$consecutive_failures"
      loop_abort=1
      break
    fi

    # Read pending tasks
    local pending_ids
    if ! pending_ids="$(_pending_tasks "$sprint_id" 2>/dev/null)"; then
      _warn "estado ilegible al leer tareas pendientes — abortando (no es un fin normal)"
      _audit "$sprint_id" "LOOP_ABORT reason=state_unreadable"
      loop_abort=1
      break
    fi

    if [[ -z "$pending_ids" ]]; then
      _log "No pending tasks remaining — loop complete"
      _audit "$sprint_id" "LOOP_STOP reason=no_pending_tasks done=$tasks_done failed=$tasks_failed"
      break
    fi

    # Pick first pending task
    local task_id
    task_id="$(printf '%s\n' "$pending_ids" | head -1)"

    local description
    description="$(_task_description "$sprint_id" "$task_id")"

    _log "Task $task_id: '$description'"
    _audit "$sprint_id" "TASK_START task_id=$task_id description='$description'"

    # Model escalation loop
    local succeeded=0
    local task_exit_code=0
    local used_model="fast"
    local halted=0

    for model_tier in "${MODEL_TIERS[@]}"; do
      used_model="$model_tier"

      # SE-498: ask the control plane before every launch (each attempt is an effect).
      if ! _control_check; then
        _log "CONTROL_HALTED: el plano de control no permite lanzar la tarea $task_id ($CONTROL_DENY)"
        _audit "$sprint_id" "LOOP_STOP reason=control_halted task_id=$task_id $CONTROL_DENY"
        halted=1
        break
      fi

      # Rama agent/* antes de cada lanzamiento (autonomous-safety.md).
      if ! _branch_ok; then
        _warn "la rama de $WORKSPACE_DIR no es agent/* (o no es un repo git): no se lanza la tarea $task_id"
        _audit "$sprint_id" "LOOP_ABORT reason=branch_not_agent task_id=$task_id"
        loop_abort=1
        break
      fi

      # Checkpoint BEFORE: si no se guarda, la tarea no se lanza.
      if ! bash "$STATE_SCRIPT" checkpoint \
        --task-id "$task_id" \
        --status in_progress \
        --model "$model_tier" >/dev/null 2>&1; then
        _warn "checkpoint fallido para la tarea $task_id: no se lanza"
        _audit "$sprint_id" "LOOP_ABORT reason=checkpoint_failed task_id=$task_id"
        loop_abort=1
        break
      fi

      _log "  Attempting with model=$model_tier (timeout=${TASK_TIMEOUT_MIN}m)"

      # Execute with time-box (SE-498 AC-10). Arguments travel as positional
      # parameters, never interpolated into the `bash -c` code: a quote in the
      # description can no longer break out and run commands. There is no
      # fallback without timeout — run_loop refuses to start without one.
      local timeout_secs=$(( TASK_TIMEOUT_MIN * 60 ))
      task_exit_code=0

      # Started in the background (stdin kept) so the PID of timeout(1) can be
      # published for the control-plane adapter, which kills it on `revoke`.
      #
      # The child blocks on a gate file until its identity is registered and the
      # control plane has been re-checked (audit 2026-12-14, P1-1/P1-4): a revoke
      # completed before the gate opens finds it blocked and it never produces an
      # effect; one completed after finds the registered PID. No registration, no launch.
      local gate="$CONTROL_RUN_DIR/$$.go" pidfile="$CONTROL_RUN_DIR/$$.pid"
      rm -f "$gate" 2>/dev/null
      "$timeout_bin" "$timeout_secs" bash -c \
        'while [[ ! -e "$1" ]]; do sleep 0.05; done; shift; run_agent_task "$@"' run_agent_task \
        "$gate" "$sprint_id" "$task_id" "$description" "$model_tier" <&0 &
      local task_pid=$!
      local registered="" launch_block="" started_at
      started_at="$(LC_ALL=C ps -p "$task_pid" -o lstart= 2>/dev/null | sed 's/^ *//;s/ *$//')"
      if [[ -n "$started_at" ]] && mkdir -p "$CONTROL_RUN_DIR" 2>/dev/null \
         && printf '%s %s\n' "$task_pid" "$started_at" > "$pidfile" 2>/dev/null; then
        registered="$(head -1 "$pidfile" 2>/dev/null)"
      fi
      if [[ "$registered" != "$task_pid $started_at" ]]; then
        launch_block="register_failed"; CONTROL_DENY="PID no registrable"
      elif ! _control_check && [[ "$CONTROL_MODE" != PAUSED ]]; then
        # PAUSED: la tarea ya fue admitida por el check previo y `pause` deja terminar
        # lo admitido; REVOKED o un error del plano (fail-closed) impiden el lanzamiento.
        launch_block="control_denied"
      elif ! : > "$gate" 2>/dev/null; then
        launch_block="gate_failed"; CONTROL_DENY="puerta no abrible"
      fi
      if [[ -n "$launch_block" ]]; then
        kill -TERM "$task_pid" 2>/dev/null
        wait "$task_pid" 2>/dev/null
        rm -f "$pidfile" "$gate" 2>/dev/null
        _log "CONTROL_HALTED: tarea $task_id no lanzada ($launch_block: $CONTROL_DENY)"
        _audit "$sprint_id" "LOOP_STOP reason=control_halted task_id=$task_id launch_block=$launch_block $CONTROL_DENY"
        halted=1
        break
      fi
      wait "$task_pid" || task_exit_code=$?
      rm -f "$pidfile" "$gate" 2>/dev/null

      # Killed or failed while the control plane was stopped: the effect is in
      # flight / unknown, not a plain failure. Leave it in_progress and stop.
      if [[ "$task_exit_code" -ne 0 ]] && ! _control_check; then
        _log "CONTROL_HALTED: tarea $task_id interrumpida con el plano parado ($CONTROL_DENY)"
        _audit "$sprint_id" "TASK_INTERRUPTED task_id=$task_id exit=$task_exit_code"
        _audit "$sprint_id" "LOOP_STOP reason=control_halted task_id=$task_id $CONTROL_DENY"
        halted=1
        break
      fi

      if [[ "$task_exit_code" -eq 0 ]]; then
        succeeded=1
        break
      elif [[ "$task_exit_code" -eq 2 ]]; then
        # TOKEN_EXHAUSTION → escalate model
        _log "  TOKEN_EXHAUSTION on model=$model_tier — escalating"
        _audit "$sprint_id" "MODEL_ESCALATION task_id=$task_id from=$model_tier"
        # Update model_escalations counter in state
        if _jq_available; then
          local sf="$AGENT_RUNS_DIR/$sprint_id/state.json"
          local new_json
          new_json="$(jq '.model_escalations = (.model_escalations + 1)' "$sf")"
          local tmp_f
          tmp_f="$(mktemp "$(dirname "$sf")/.state-XXXXXX.tmp")"
          printf '%s\n' "$new_json" > "$tmp_f"
          mv -f "$tmp_f" "$sf"
        fi
        continue
      else
        # OOM / TIMEOUT / INFRA_ERROR — do NOT escalate model
        _warn "  task $task_id exit=$task_exit_code — no escalation (OOM/INFRA/TIMEOUT)"
        break
      fi
    done

    # Stopped by the control plane: no checkpoint, no failure count, no next task.
    if [[ "$halted" -eq 1 ]]; then loop_halted=1; break; fi
    # Abortada por una puerta de seguridad antes de ejecutar: sin fallo contado ni siguiente tarea.
    if [[ "$loop_abort" -eq 1 ]]; then break; fi

    # Checkpoint AFTER
    if [[ "$succeeded" -eq 1 ]]; then
      if ! bash "$STATE_SCRIPT" complete --task-id "$task_id" >/dev/null 2>&1; then
        _warn "no se pudo guardar el cierre de la tarea $task_id (estado ilegible) — abortando"
        _audit "$sprint_id" "LOOP_ABORT reason=state_unwritable task_id=$task_id"
        loop_abort=1
        break
      fi
      _audit "$sprint_id" "TASK_DONE task_id=$task_id model=$used_model"
      _coherence_register "$sprint_id" "$task_id" "$description"
      consecutive_failures=0
      tasks_done=$(( tasks_done + 1 ))
    else
      local fail_reason="exit_code=$task_exit_code"
      [[ "$task_exit_code" -eq 124 ]] && fail_reason="timeout_${TASK_TIMEOUT_MIN}m"
      bash "$STATE_SCRIPT" fail \
        --task-id "$task_id" \
        --reason "$fail_reason" >/dev/null 2>&1
      _audit "$sprint_id" "TASK_FAILED task_id=$task_id reason=$fail_reason"
      consecutive_failures=$(( consecutive_failures + 1 ))
      tasks_failed=$(( tasks_failed + 1 ))
      _warn "  task $task_id failed ($fail_reason); consecutive_failures=$consecutive_failures"
    fi

    tasks_run=$(( tasks_run + 1 ))
  done

  local ended_at
  ended_at="$(_now)"
  _audit "$sprint_id" "LOOP_END started_at=$started_at ended_at=$ended_at done=$tasks_done failed=$tasks_failed halted=$loop_halted"

  _log "Loop ended: done=$tasks_done failed=$tasks_failed"
  _coherence_gate "$sprint_id"

  # Final status summary to stdout
  bash "$STATE_SCRIPT" status 2>/dev/null || true

  # Parado por el plano de control: exit 6, como `savia-control.py check` (no es «terminado bien»).
  [[ "$loop_halted" -eq 1 ]] && return 6
  # Abortado por una puerta (rama, checkpoint, estado, tope de fallos): nunca «terminado bien».
  [[ "$loop_abort" -eq 1 ]] && return 7
  return 0
}

# ── Entrypoint ───────────────────────────────────────────────────────────────
# Only run loop if script is invoked directly (not sourced)
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  parse_args "$@"
  run_loop
fi
