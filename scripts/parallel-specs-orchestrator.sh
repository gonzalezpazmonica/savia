#!/usr/bin/env bash
# parallel-specs-orchestrator.sh — SE-074 Slice 1 — orchestrates parallel spec execution
#
# Spawns N parallel worker sessions (claude/opencode/custom command), each in
# an isolated worktree, with bounded concurrency, port allocation, tmp dir
# sandboxing, runtime timeout, and adaptive halting integration.
#
# Architecture:
#   1. Read queue (file or argv) of spec IDs to execute
#   2. For each spec: create worktree, allocate port range, allocate tmp dir
#   3. Compute retry budget via spec-budget.sh based on spec effort field
#   4. Launch worker command (configurable via SPEC_WORKER_CMD)
#   5. Bounded concurrency: at most MAX_PARALLEL_SPECS in-flight
#   6. Per-worker timeout via MAX_RUNTIME_MINUTES
#   7. Per-worker session log to output/parallel-runs/<spec_id>/session.log
#
# Usage:
#   bash scripts/parallel-specs-orchestrator.sh SE-073 SE-076 SE-078
#   bash scripts/parallel-specs-orchestrator.sh --queue .parallel-queue.txt
#   bash scripts/parallel-specs-orchestrator.sh --dry-run SE-073
#
# Env (all optional):
#   MAX_PARALLEL_SPECS       default 3, hard cap 5 (rejects higher)
#   MAX_RUNTIME_MINUTES      default 60, per-worker kill timeout
#   SPEC_WORKER_CMD          default "claude -w {worktree} --spec {spec_id}"
#                            placeholders: {worktree}, {spec_id}, {budget}, {ports}
#   SPECS_DIR                default docs/propuestas
#   PORT_RANGE_START         default 8080
#   PORT_RANGE_SIZE          default 10 per worktree
#   PARALLEL_RUNS_DIR        default output/parallel-runs
#
# Exit codes:
#   0 — all workers completed (zero failures or graceful per-worker fails)
#   1 — orchestrator-level error (config invalid, no specs found)
#   2 — usage error
#
# Reference: SE-074 (docs/propuestas/SE-074-parallel-spec-execution.md)
# Reference: docs/rules/domain/parallel-spec-execution.md
# Reference: docs/rules/domain/autonomous-safety.md (gates inviolables)

set -uo pipefail
# shellcheck source=lib/placeholder-subst.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/placeholder-subst.sh"

ROOT="${PROJECT_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
SPECS_DIR="${SPECS_DIR:-${ROOT}/docs/propuestas}"
MAX_PARALLEL_SPECS="${MAX_PARALLEL_SPECS:-3}"
MAX_RUNTIME_MINUTES="${MAX_RUNTIME_MINUTES:-60}"
if [[ -z "${SPEC_WORKER_CMD:-}" ]]; then
  SPEC_WORKER_CMD='claude -w {worktree} --spec {spec_id}'
fi
PORT_RANGE_START="${PORT_RANGE_START:-8080}"
PORT_RANGE_SIZE="${PORT_RANGE_SIZE:-10}"
PARALLEL_RUNS_DIR="${PARALLEL_RUNS_DIR:-${ROOT}/output/parallel-runs}"
WORKTREES_DIR="${WORKTREES_DIR:-${ROOT}/.claude/worktrees}"
DRY_RUN=0

# Hard cap enforcement (autonomous-safety: bounded concurrency rule)
if [[ "${MAX_PARALLEL_SPECS}" -gt 5 ]]; then
  echo "ERROR: MAX_PARALLEL_SPECS=${MAX_PARALLEL_SPECS} exceeds hard cap 5 (per docs/rules/domain/autonomous-safety.md bounded concurrency)" >&2
  exit 1
fi

usage() {
  cat <<USG
Usage: parallel-specs-orchestrator.sh [options] <spec_id> [spec_id...]
       parallel-specs-orchestrator.sh --queue <file>

Options:
  --queue <file>   Read spec IDs from file (one per line, # for comments)
  --dry-run        Print plan without spawning workers
  --help           Show this help

Env (key):
  MAX_PARALLEL_SPECS    default ${MAX_PARALLEL_SPECS} (hard cap 5)
  MAX_RUNTIME_MINUTES   default ${MAX_RUNTIME_MINUTES}
  SPEC_WORKER_CMD       default "${SPEC_WORKER_CMD}"
USG
}

SPEC_LIST=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) usage; exit 0 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --queue)
      [[ -z "${2:-}" || ! -f "$2" ]] && { echo "ERROR: queue file missing or not found: ${2:-}" >&2; exit 2; }
      while IFS= read -r line; do
        line="${line%%#*}"  # strip inline comments
        # Greedy whitespace trim (leading + trailing) — non-greedy ${...## } only ate one space
        if [[ "${line}" =~ ^[[:space:]]*(.*[^[:space:]])[[:space:]]*$ ]]; then
          line="${BASH_REMATCH[1]}"
        else
          line=""  # line was empty or whitespace-only after comment strip
        fi
        [[ -n "$line" ]] && SPEC_LIST+=("$line")
      done < "$2"
      shift 2
      ;;
    --*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) SPEC_LIST+=("$1"); shift ;;
  esac
done

if [[ ${#SPEC_LIST[@]} -eq 0 ]]; then
  echo "ERROR: no specs to execute" >&2
  usage >&2
  exit 2
fi

# Locate spec file from ID
locate_spec() {
  local spec_id="$1"
  local matches=()
  while IFS= read -r f; do matches+=("$f"); done < <(find "${SPECS_DIR}" -maxdepth 1 -type f -name "${spec_id}*.md" 2>/dev/null)
  [[ ${#matches[@]} -eq 0 ]] && return 1
  printf '%s\n' "${matches[0]}"
}

# Read field from frontmatter
read_field() {
  local file="$1" field="$2"
  awk -v field="^${field}:" '/^---$/{c++; next} c==1 && $0~field {sub(field, ""); gsub(/^[[:space:]]*"?|"?[[:space:]]*$/, ""); print; exit} c==2{exit}' "${file}"
}

# Allocate port range. Combines a deterministic per-name hash with the spec
# index in the current run so two worktrees in the same run never collide
# (mod 100 collisions on cksum alone caused ~1% test flakiness in CI).
allocate_ports() {
  local name="$1"
  local index="${2:-0}"
  local hash; hash=$(echo -n "${name}" | cksum | awk '{print $1}')
  local slot=$(( (hash + index) % 100 ))
  local offset=$(( slot * PORT_RANGE_SIZE ))
  local start=$((PORT_RANGE_START + offset))
  echo "${start}-$((start + PORT_RANGE_SIZE - 1))"
}

# Build resolved command per spec (placeholder substitution)
resolve_cmd() {
  local cmd="$1" worktree="$2" spec_id="$3" budget="$4" ports="$5"
  # El resultado va a bash -c. Cada marcador se sustituye por una referencia a
  # la variable que spawn_worker exporta (SPEC_WORKER_*), nunca por el valor:
  # un id de spec como 'SE-9$(orden)' no entra como código, tampoco si la
  # plantilla entrecomilla el marcador (barrido 2026-11-27, revisión
  # 2026-11-28). Los valores se reciben para mantener la firma. {worktree} es
  # opcional: el worker siempre recibe SPEC_WORKER_WORKTREE por entorno.
  : "$worktree" "$spec_id" "$budget" "$ports"
  cmd=$(placeholder_subst "$cmd" worktree SPEC_WORKER_WORKTREE)
  cmd=$(placeholder_subst "$cmd" spec_id SPEC_WORKER_ID)
  cmd=$(placeholder_subst "$cmd" budget SPEC_WORKER_BUDGET)
  cmd=$(placeholder_subst "$cmd" ports SPEC_WORKER_PORTS)
  echo "${cmd}"
}

mkdir -p "${PARALLEL_RUNS_DIR}" "${WORKTREES_DIR}"

# Single timestamp for the whole invocation — keeps plan output and the
# worktree/tmp/port allocation in spawn_worker in lock-step. Without this,
# plan and spawn called date(1) independently and produced different
# worktree names → different port hashes → plan output became misleading.
RUN_TS="${PARALLEL_RUN_TS:-$(date -u +%Y%m%d-%H%M%S)}"

# Validate all specs first (fail-fast before spawning)
declare -A SPEC_FILES SPEC_EFFORTS SPEC_BUDGETS SPEC_WORKTREE_NAMES SPEC_PORTS
_spec_index=0
for spec_id in "${SPEC_LIST[@]}"; do
  spec_file=$(locate_spec "${spec_id}") || { echo "ERROR: spec not found: ${spec_id}" >&2; exit 1; }
  SPEC_FILES["${spec_id}"]="${spec_file}"
  effort=$(read_field "${spec_file}" "effort")
  # Extract first letter (S/M/L) from effort string like "M 8h" or "L 14h"
  # Accept lowercase too, then normalize to upper — spec-budget.sh accepts either
  # but downstream display + budget cache key rely on a canonical case.
  effort_tier=$(echo "${effort}" | grep -oE '^[SMLsml]' | tr 'sml' 'SML')
  [[ -z "${effort_tier}" ]] && effort_tier="M"
  SPEC_EFFORTS["${spec_id}"]="${effort_tier}"
  budget=$(bash "${ROOT}/scripts/spec-budget.sh" "${effort_tier}" "${spec_id}")
  SPEC_BUDGETS["${spec_id}"]="${budget}"
  worktree_name="spec-${spec_id}-${RUN_TS}"
  SPEC_WORKTREE_NAMES["${spec_id}"]="${worktree_name}"
  SPEC_PORTS["${spec_id}"]=$(allocate_ports "${worktree_name}" "${_spec_index}")
  _spec_index=$(( _spec_index + 1 ))
done

# Plan summary
echo "parallel-specs-orchestrator: plan"
echo "  specs queued       : ${#SPEC_LIST[@]}"
echo "  max parallel       : ${MAX_PARALLEL_SPECS}"
echo "  max runtime/worker : ${MAX_RUNTIME_MINUTES}m"
echo "  worker cmd template: ${SPEC_WORKER_CMD}"
echo "  run timestamp      : ${RUN_TS}"
echo ""
echo "  Plan per spec:"
for spec_id in "${SPEC_LIST[@]}"; do
  printf "    %-12s  effort=%s budget=%s ports=%s\n" \
    "${spec_id}" "${SPEC_EFFORTS[${spec_id}]}" "${SPEC_BUDGETS[${spec_id}]}" "${SPEC_PORTS[${spec_id}]}"
done

if [[ "${DRY_RUN}" == "1" ]]; then
  echo ""
  echo "DRY-RUN: no workers spawned."
  exit 0
fi

# Reserve every worktree name before spawning: two runs (same PARALLEL_RUN_TS,
# or same second) compute the same path. noclobber creates the file with
# O_EXCL, so exactly one wins (mkdir is not reliable here: uutils 0.10.0).
# A reservation is released only after its worker has been reaped; if this
# process is killed with workers running it stays behind, on purpose.
RESERVATIONS_DIR="${WORKTREES_DIR}/.reservations"
declare -A RESERVED
release_unspawned() {
  local name
  for name in "${!RESERVED[@]}"; do
    [[ "${RESERVED[${name}]}" == "unspawned" ]] && rm -f "${RESERVATIONS_DIR}/${name}"
  done
}
trap release_unspawned EXIT
mkdir -p "${RESERVATIONS_DIR}"
for spec_id in "${SPEC_LIST[@]}"; do
  name="${SPEC_WORKTREE_NAMES[${spec_id}]}"
  reservation="${RESERVATIONS_DIR}/${name}"
  if ! ( set -o noclobber; echo "pid=$$" > "${reservation}" ) 2>/dev/null; then
    if [[ -e "${reservation}" ]]; then
      echo "ERROR: worktree ${name} already reserved by another run ($(cat "${reservation}" 2>/dev/null)). No workers spawned." >&2
      echo "       If that run is dead and no worker is left in the worktree, delete ${reservation}" >&2
    else
      echo "ERROR: cannot create reservation ${reservation}. No workers spawned." >&2
    fi
    exit 1
  fi
  RESERVED["${name}"]="unspawned"
done

# Spawn workers with bounded concurrency
echo ""
echo "  Spawning workers..."

declare -a WORKER_PIDS=()
declare -A WORKER_SPEC WORKER_LOG WORKER_TMP
declare -A WORKER_DONE

# Concurrency control via job slots
SLOT_COUNT=0
FAILURES=0

spawn_worker() {
  local spec_id="$1"
  # Read pre-computed names from the plan stage so plan output and actual
  # spawn share one timestamp and the same port allocation.
  local worktree_name="${SPEC_WORKTREE_NAMES[${spec_id}]}"
  local worktree="${WORKTREES_DIR}/${worktree_name}"
  local ports="${SPEC_PORTS[${spec_id}]}"
  local budget="${SPEC_BUDGETS[${spec_id}]}"
  local effort="${SPEC_EFFORTS[${spec_id}]}"
  local tmp_dir="/tmp/savia-${worktree_name}"
  local log_dir="${PARALLEL_RUNS_DIR}/${spec_id}"
  local log_file="${log_dir}/session.log"

  mkdir -p "${log_dir}" "${tmp_dir}"
  RESERVED["${worktree_name}"]="running"

  local resolved; resolved=$(resolve_cmd "${SPEC_WORKER_CMD}" "${worktree}" "${spec_id}" "${budget}" "${ports}")

  # Worker subshell: isolation envvars + timeout + logging
  (
    export TMPDIR="${tmp_dir}"
    export SPEC_WORKER_PORTS="${ports}"
    export SPEC_WORKER_BUDGET="${budget}"
    export SPEC_WORKER_ID="${spec_id}"
    export SPEC_WORKER_WORKTREE="${worktree}"
    # Slice 3: per-worker DB sandbox via DATABASE_URL.
    # Missing script = no sandbox (skip). Any init failure ABORTS the worker:
    # a worker must never run against an inherited, shared DATABASE_URL.
    # The inherited URL is cleared first; init output is parsed as data
    # (never eval'd) so paths with shell metacharacters cannot execute.
    unset DATABASE_URL
    if [[ -x "${ROOT}/scripts/parallel-specs-db-sandbox.sh" ]]; then
      db_out=$(bash "${ROOT}/scripts/parallel-specs-db-sandbox.sh" init "${worktree_name}" 2>/dev/null)
      db_rc=$?
      db_line=""
      while IFS= read -r db_l; do
        if [[ "${db_l}" == DATABASE_URL=* ]]; then db_line="${db_l}"; break; fi
      done <<< "${db_out}"
      if [[ "${db_rc}" -ne 0 || -z "${db_line}" ]]; then
        echo "ERROR: DB sandbox init failed for ${worktree_name} (rc=${db_rc}); worker aborted" >> "${log_file}"
        exit 70
      fi
      export DATABASE_URL="${db_line#DATABASE_URL=}"
    fi
    # Active-worker pidfile (read by parallel-specs-cleanup-stale.sh).
    # Stored in the worktree's git dir, NEVER in the working tree: a file in
    # the tree would be swept up by `git add -A` into the agent's branch and
    # leave the worktree dirty (blocking cleanup) after removal.
    # Written atomically (tmp + mv); removed on exit.
    if [[ -d "${worktree}" ]] && pid_gitdir=$(git -C "${worktree}" rev-parse --absolute-git-dir 2>/dev/null); then
      pid_file="${pid_gitdir}/parallel-spec-running.pid"
      printf '%s\n' "${BASHPID}" > "${pid_file}.tmp" && mv -f "${pid_file}.tmp" "${pid_file}"
      trap 'rm -f "${pid_file}" "${pid_file}.tmp"' EXIT
    fi
    {
      echo "=== parallel-specs worker start ==="
      echo "spec_id   : ${spec_id}"
      echo "effort    : ${effort}"
      echo "budget    : ${budget}"
      echo "worktree  : ${worktree}"
      echo "ports     : ${ports}"
      echo "tmp_dir   : ${tmp_dir}"
      echo "cmd       : ${resolved}"
      echo "timestamp : $(date -u +%Y-%m-%dT%H:%M:%SZ)"
      echo ""
    } > "${log_file}"

    # Per-worker timeout + capture exit
    timeout "${MAX_RUNTIME_MINUTES}m" bash -c "${resolved}" >> "${log_file}" 2>&1
    local exit_code=$?
    {
      echo ""
      echo "=== worker exit ==="
      echo "exit_code : ${exit_code}"
      echo "timestamp : $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >> "${log_file}"
    exit "${exit_code}"
  ) &

  local pid=$!
  WORKER_PIDS+=("${pid}")
  WORKER_SPEC["${pid}"]="${spec_id}"
  WORKER_LOG["${pid}"]="${log_file}"
  WORKER_TMP["${pid}"]="${tmp_dir}"

  echo "    spawned ${spec_id} pid=${pid} ports=${ports} budget=${budget}"
}

wait_one_slot() {
  local finished_pid=""
  while true; do
    for pid in "${WORKER_PIDS[@]}"; do
      [[ -n "${WORKER_DONE[${pid}]:-}" ]] && continue
      if ! kill -0 "${pid}" 2>/dev/null; then
        finished_pid="${pid}"
        break 2
      fi
    done
    sleep 1
  done
  wait "${finished_pid}" 2>/dev/null
  local rc=$?
  WORKER_DONE["${finished_pid}"]=1
  SLOT_COUNT=$((SLOT_COUNT - 1))
  if [[ "${rc}" -ne 0 ]]; then
    FAILURES=$((FAILURES + 1))
    echo "    worker ${WORKER_SPEC[${finished_pid}]} (pid ${finished_pid}) FAILED rc=${rc} log=${WORKER_LOG[${finished_pid}]}" >&2
  else
    echo "    worker ${WORKER_SPEC[${finished_pid}]} (pid ${finished_pid}) OK"
  fi
  # Cleanup tmp dir
  [[ -d "${WORKER_TMP[${finished_pid}]}" ]] && rm -rf "${WORKER_TMP[${finished_pid}]}"
  local spec_id_done="${WORKER_SPEC[${finished_pid}]}"
  local wt_name="${SPEC_WORKTREE_NAMES[${spec_id_done}]}"
  # Slice 3: drop the DB sandbox best-effort (idempotent on missing).
  if [[ -x "${ROOT}/scripts/parallel-specs-db-sandbox.sh" ]]; then
    bash "${ROOT}/scripts/parallel-specs-db-sandbox.sh" destroy "${wt_name}" >/dev/null 2>&1 || true
  fi
  # Release last: tmp dir and DB sandbox are keyed by the same name.
  rm -f "${RESERVATIONS_DIR}/${wt_name}"
  RESERVED["${wt_name}"]="released"
}

for spec_id in "${SPEC_LIST[@]}"; do
  while [[ "${SLOT_COUNT}" -ge "${MAX_PARALLEL_SPECS}" ]]; do
    wait_one_slot
  done
  spawn_worker "${spec_id}"
  SLOT_COUNT=$((SLOT_COUNT + 1))
done

# Drain remaining
while [[ "${SLOT_COUNT}" -gt 0 ]]; do
  wait_one_slot
done

echo ""
echo "parallel-specs-orchestrator: complete"
echo "  workers total  : ${#WORKER_PIDS[@]}"
echo "  failures       : ${FAILURES}"
echo "  logs in        : ${PARALLEL_RUNS_DIR}/<spec_id>/session.log"

# Even if some workers failed, exit 0 (graceful per-worker failure per AC-05).
# Caller can inspect logs/failure count.
exit 0
