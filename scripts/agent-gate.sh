#!/usr/bin/env bash
# agent-gate.sh — SE-216 Slice 2: inherited quality gates for agent runs
# Ref: docs/propuestas/SE-216-evo-patterns.md
set -uo pipefail

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_usage() {
  cat >&2 <<'EOF'
Usage: agent-gate.sh <subcommand> [options]

Subcommands:
  add     --run-id X --name N --phase pre|post --cmd "CMD" --on-fail block|warn|skip [--branch B]
  run     --run-id X --branch B --phase pre|post
  status  --run-id X

Global gates (no --branch) are inherited by every branch in the run.
State is persisted in .evo/{run_id}/gates.json.
EOF
  exit 1
}

_die() {
  echo "ERROR: $*" >&2
  exit 1
}

_check_run_id() {
  if [[ ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ || "$1" == *..* ]]; then
    _die "invalid --run-id '$1' (allowed: [A-Za-z0-9][A-Za-z0-9._-]{0,127}, no '..')"
  fi
}

_evo_dir() {
  local run_id="$1"
  echo ".evo/${run_id}"
}

_gates_file() {
  local run_id="$1"
  echo "$(_evo_dir "$run_id")/gates.json"
}

# Portable JSON engine: python3 with FIXED code. Every value goes in as argv,
# never interpolated into source (audit P1-2). One module serves all subcommands.
_gates_py() {
  python3 -c '
import base64, fcntl, json, os, sys, tempfile

PHASES = ("pre", "post")
ON_FAIL = ("block", "warn", "skip")

def fail(msg):
    sys.stderr.write("ERROR: " + msg + "\n")
    sys.exit(1)

def load(path):
    try:
        with open(path) as fh:
            data = json.load(fh)
    except (OSError, ValueError) as e:
        fail("cannot read gates file %s: %s" % (path, e))
    # Full schema validation before any filtering (audit P1-1).
    if not isinstance(data, dict) or not isinstance(data.get("gates"), list):
        fail("invalid gates file %s: expected {\"gates\": [...]}" % path)
    for i, g in enumerate(data["gates"]):
        if not isinstance(g, dict):
            fail("invalid gate #%d in %s: not an object" % (i, path))
        for k in ("name", "cmd"):
            if not isinstance(g.get(k), str) or not g[k]:
                fail("invalid gate #%d in %s: missing/empty %s" % (i, path, k))
        if g.get("phase") not in PHASES:
            fail("invalid gate #%d in %s: bad phase" % (i, path))
        if g.get("on_fail") not in ON_FAIL:
            fail("invalid gate #%d in %s: unknown on_fail %r" % (i, path, g.get("on_fail")))
        if g.get("branch") is not None and not isinstance(g.get("branch"), str):
            fail("invalid gate #%d in %s: bad branch" % (i, path))
    return data

def b64(x):
    return base64.b64encode(x.encode()).decode()

mode = sys.argv[1]
if mode == "add":
    path, run_id, name, phase, cmd, on_fail, branch, created = sys.argv[2:10]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # Per-run lock from read to atomic replace (audit P2-2).
    with open(path + ".lock", "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        if os.path.exists(path):
            data = load(path)
        else:
            data = {"run_id": run_id, "gates": []}
        data["gates"].append({"name": name, "phase": phase, "cmd": cmd,
                              "on_fail": on_fail, "branch": branch or None,
                              "created": created})
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".gates.")
        try:
            with os.fdopen(fd, "w") as fh:
                json.dump(data, fh, indent=2)
                fh.write("\n")
            os.replace(tmp, path)
        except OSError as e:
            try:
                os.unlink(tmp)
            except OSError as rm_err:
                sys.stderr.write("WARN: cannot remove temp file %s: %s\n" % (tmp, rm_err))
            fail("cannot write %s: %s" % (path, e))
elif mode == "select":
    path, branch, phase = sys.argv[2:5]
    data = load(path)
    for g in data["gates"]:
        if g["phase"] != phase:
            continue
        if g.get("branch") is None or g["branch"] == branch:
            print(b64(g["name"]), g["on_fail"], b64(g["cmd"]))
elif mode == "status":
    path, run_id = sys.argv[2:4]
    gates = load(path)["gates"]
    if not gates:
        print("No gates defined for run: " + run_id)
        sys.exit(0)
    print("%-30s %-6s %-8s %-30s" % ("GATE", "PHASE", "ON-FAIL", "BRANCH"))
    print("-" * 78)
    for g in gates:
        print("%-30s %-6s %-8s %-30s" % (g["name"], g["phase"], g["on_fail"], g.get("branch") or "(global)"))
else:
    fail("internal: unknown mode " + mode)
' "$@"
}

# Run an authorized command string as a script FILE in a separate bash process:
# the command is data written to disk, never spliced into a `bash -c` program.
_run_isolated() {
  local f rc
  f="$(mktemp)" || return 70
  printf '%s\n' "$1" > "$f"
  bash -uo pipefail "$f"
  rc=$?
  rm -f "$f"
  return $rc
}

_b64d() { printf '%s' "$1" | base64 -d; }

# ---------------------------------------------------------------------------
# Subcommand: add
# ---------------------------------------------------------------------------

cmd_add() {
  local run_id="" name="" phase="" cmd="" on_fail="block" branch=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id|--name|--phase|--cmd|--on-fail|--branch)
        [[ $# -ge 2 ]] || _die "option $1 requires a value" ;;
    esac
    case "$1" in
      --run-id)   run_id="$2";   shift 2 ;;
      --name)     name="$2";     shift 2 ;;
      --phase)    phase="$2";    shift 2 ;;
      --cmd)      cmd="$2";      shift 2 ;;
      --on-fail)  on_fail="$2";  shift 2 ;;
      --branch)   branch="$2";   shift 2 ;;
      *) _die "Unknown option for add: $1" ;;
    esac
  done

  [[ -z "$run_id" ]]   && _die "--run-id is required"
  [[ -z "$name" ]]     && _die "--name is required"
  [[ -z "$phase" ]]    && _die "--phase is required"
  [[ -z "$cmd" ]]      && _die "--cmd is required"
  _check_run_id "$run_id"

  [[ "$phase" == "pre" || "$phase" == "post" ]] \
    || _die "--phase must be 'pre' or 'post'"
  [[ "$on_fail" == "block" || "$on_fail" == "warn" || "$on_fail" == "skip" ]] \
    || _die "--on-fail must be 'block', 'warn', or 'skip'"

  local file created
  file="$(_gates_file "$run_id")"
  created="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  _gates_py add "$file" "$run_id" "$name" "$phase" "$cmd" "$on_fail" "$branch" "$created" \
    || _die "could not add gate '${name}' to run '${run_id}'"

  echo "Gate '${name}' added to run '${run_id}'" \
    "${branch:+(branch: ${branch})}" \
    "(phase=${phase}, on-fail=${on_fail})"
}

# ---------------------------------------------------------------------------
# Subcommand: run
# ---------------------------------------------------------------------------

cmd_run() {
  local run_id="" branch="" phase=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id|--branch|--phase)
        [[ $# -ge 2 ]] || _die "option $1 requires a value" ;;
    esac
    case "$1" in
      --run-id)  run_id="$2";  shift 2 ;;
      --branch)  branch="$2";  shift 2 ;;
      --phase)   phase="$2";   shift 2 ;;
      *) _die "Unknown option for run: $1" ;;
    esac
  done

  [[ -z "$run_id" ]]  && _die "--run-id is required"
  [[ -z "$branch" ]]  && _die "--branch is required"
  [[ -z "$phase" ]]   && _die "--phase is required"
  _check_run_id "$run_id"

  [[ "$phase" == "pre" || "$phase" == "post" ]] \
    || _die "--phase must be 'pre' or 'post'"

  local file
  file="$(_gates_file "$run_id")"
  [[ -f "$file" ]] || _die "run_id '${run_id}' not found — no gates.json at ${file}"

  # Any read/validation error aborts: success-without-gates is reserved for a
  # VALID list that has no matching gate (audit P1-1).
  local selected
  selected="$(_gates_py select "$file" "$branch" "$phase")" || exit 1

  if [[ -z "$selected" ]]; then
    echo "No ${phase} gates for run '${run_id}' branch '${branch}'"
    exit 0
  fi

  local line b64name gon_fail b64cmd gname gcmd exit_code
  while IFS=' ' read -r b64name gon_fail b64cmd; do
    gname="$(_b64d "$b64name")"
    gcmd="$(_b64d "$b64cmd")"

    # Each gate runs in its own process: an `exit 0` inside it cannot end the
    # supervisor before later gates are checked (audit P1-3).
    exit_code=0
    _run_isolated "$gcmd" >/dev/null 2>&1 </dev/null || exit_code=$?

    if [[ $exit_code -eq 0 ]]; then
      echo "GATE OK: ${gname}"
    else
      case "$gon_fail" in
        block)
          echo "GATE FAILED: ${gname}" >&2
          exit 1
          ;;
        warn)
          echo "WARNING: gate '${gname}' failed (exit ${exit_code}) — continuing" >&2
          ;;
        skip)
          # silent
          ;;
        *)
          echo "GATE FAILED: ${gname} (unknown on_fail '${gon_fail}')" >&2
          exit 1
          ;;
      esac
    fi
  done <<< "$selected"

  exit 0
}

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------

cmd_status() {
  local run_id=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id) run_id="$2"; shift 2 ;;
      *) _die "Unknown option for status: $1" ;;
    esac
  done

  [[ -z "$run_id" ]] && _die "--run-id is required"
  _check_run_id "$run_id"

  local file
  file="$(_gates_file "$run_id")"
  [[ -f "$file" ]] || _die "run_id '${run_id}' not found — no gates.json at ${file}"

  _gates_py status "$file" "$run_id"
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

[[ $# -lt 1 ]] && _usage

SUBCOMMAND="$1"
shift

case "$SUBCOMMAND" in
  add)    cmd_add    "$@" ;;
  run)    cmd_run    "$@" ;;
  status) cmd_status "$@" ;;
  *)
    echo "ERROR: Unknown subcommand '${SUBCOMMAND}'" >&2
    _usage
    ;;
esac
