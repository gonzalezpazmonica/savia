#!/usr/bin/env bash
# agent-surface-guard.sh — SE-217 Slice 3: declared editable surface for agent runs
# Ref: docs/propuestas/SE-217-autoresearch-patterns.md
set -uo pipefail

# ── Path resolution ──────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACE_DIR="${SAVIA_WORKSPACE_DIR:-${CLAUDE_PROJECT_DIR:-${OPENCODE_PROJECT_DIR:-$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || pwd)}}}"
EVO_DIR="${SAVIA_EVO_DIR:-${WORKSPACE_DIR}/.evo}"

# ── Default surface (safe) ────────────────────────────────────────────────────
DEFAULT_EDITABLE="output/ projects/ tests/"
DEFAULT_READONLY="CLAUDE.md opencode.json .claude/ scripts/ docs/rules/"
DEFAULT_FORBIDDEN=".git/ .confidentiality-signature .claude/settings.json"

# ── Helpers ──────────────────────────────────────────────────────────────────
_now()  { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

_usage() {
  cat >&2 <<'EOF'
Usage:
  agent-surface-guard.sh declare --run-id ID --editable "..." --readonly "..." --forbidden "..."
  agent-surface-guard.sh verify [--run-id ID]
  agent-surface-guard.sh context --run-id ID
  agent-surface-guard.sh list
EOF
  exit 1
}

# Contención de rutas común (L13). Sin el helper no se sigue: falla cerrado.
# shellcheck source=lib/path-contain.sh
source "${SCRIPT_DIR}/lib/path-contain.sh" || {
  echo "ERROR: cannot load ${SCRIPT_DIR}/lib/path-contain.sh" >&2
  exit 1
}

# run_id es un nombre de directorio bajo .evo, nunca una ruta: expresión cerrada
# (más estricta que require_safe_id: empieza por alfanumérico y tiene tope de 128)
# y la ruta derivada, resuelta, debe quedar dentro de EVO_DIR.
_check_run_id() {
  if [[ ! "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$ ]] || ! require_safe_id "$1"; then
    echo "ERROR: invalid --run-id '$1' (allowed: [A-Za-z0-9][A-Za-z0-9._-]{0,127})" >&2
    exit 1
  fi
  if ! require_contained "$EVO_DIR" "${EVO_DIR}/$1"; then
    echo "ERROR: invalid --run-id '$1' (resolves outside ${EVO_DIR})" >&2
    exit 1
  fi
}

# Check whether a file path matches any pattern in a space-separated list.
# Patterns ending in / are treated as directory prefixes.
_matches_surface() {
  local file="$1"
  local patterns="$2"
  local p
  for p in $patterns; do
    local pbase="${p%/}"
    if [[ "$file" == "$pbase" || "$file" == "$pbase/"* ]]; then
      return 0
    fi
  done
  return 1
}

# ── Subcommand: declare ───────────────────────────────────────────────────────
cmd_declare() {
  local run_id="" editable="" readonly_list="" forbidden=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id)    run_id="$2";        shift 2 ;;
      --editable)  editable="$2";      shift 2 ;;
      --readonly)  readonly_list="$2"; shift 2 ;;
      --forbidden) forbidden="$2";     shift 2 ;;
      *) echo "ERROR: Unknown argument: $1" >&2; _usage ;;
    esac
  done

  if [[ -z "$run_id" ]]; then
    echo "ERROR: --run-id is required for declare" >&2
    exit 1
  fi
  _check_run_id "$run_id"

  local run_dir="${EVO_DIR}/${run_id}"
  mkdir -p "$run_dir"

  # The lists go in as argv and json.dumps escapes them: never printf into JSON.
  python3 -c '
import json, sys
run_id, ts, ed, ro, fb, out = sys.argv[1:7]
d = {"run_id": run_id, "declared_at": ts,
     "editable": ed.split(), "readonly": ro.split(), "forbidden": fb.split()}
with open(out, "w") as f:
    json.dump(d, f, indent=2, ensure_ascii=False)
    f.write("\n")
' "$run_id" "$(_now)" "${editable:-}" "${readonly_list:-}" "${forbidden:-}" "${run_dir}/surface.json" || {
    echo "ERROR: could not write ${run_dir}/surface.json" >&2
    exit 1
  }

  echo "Surface declared for run '${run_id}' -> ${run_dir}/surface.json"
}

# ── Subcommand: verify ────────────────────────────────────────────────────────
cmd_verify() {
  local run_id=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id) run_id="$2"; shift 2 ;;
      *) echo "ERROR: Unknown argument: $1" >&2; _usage ;;
    esac
  done

  local editable readonly_list forbidden

  if [[ -z "$run_id" ]]; then
    editable="$DEFAULT_EDITABLE"
    readonly_list="$DEFAULT_READONLY"
    forbidden="$DEFAULT_FORBIDDEN"
  else
    _check_run_id "$run_id"
    local surface_file="${EVO_DIR}/${run_id}/surface.json"
    if [[ ! -f "$surface_file" ]]; then
      echo "ERROR: No surface.json found for run '${run_id}' at ${surface_file}" >&2
      exit 1
    fi
    # One read, full type validation: a malformed list must never degrade to
    # "no prohibitions" while editable stays in force (audit P1-4).
    local parsed
    parsed="$(python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except (OSError, ValueError) as e:
    sys.stderr.write("ERROR: unreadable surface.json: %s\n" % e); sys.exit(1)
if not isinstance(d, dict):
    sys.stderr.write("ERROR: surface.json is not an object\n"); sys.exit(1)
for k in ("editable", "readonly", "forbidden"):
    v = d.get(k)
    if not isinstance(v, list) or not all(isinstance(x, str) and x and len(x.split()) == 1 for x in v):
        sys.stderr.write("ERROR: surface.json field %r must be a list of path patterns\n" % k); sys.exit(1)
    print(" ".join(v))
' "$surface_file")" || exit 1
    local -a _lists
    mapfile -t _lists <<< "$parsed"
    editable="${_lists[0]-}"
    readonly_list="${_lists[1]-}"
    forbidden="${_lists[2]-}"
  fi

  # Staged paths: --no-renames reports both ends of a move (so the removal of a
  # protected origin is checked too), -z keeps odd names intact, and the git
  # status is checked before deciding "nothing staged" (audit P1-4/P1-5).
  local staged_tmp
  staged_tmp="$(mktemp)" || { echo "ERROR: cannot create temp file" >&2; exit 1; }
  if ! git -C "$WORKSPACE_DIR" diff --cached --name-only --no-renames -z > "$staged_tmp" 2>/dev/null; then
    rm -f "$staged_tmp"
    echo "ERROR: cannot read staged changes in ${WORKSPACE_DIR} (git failed) — refusing to approve" >&2
    exit 1
  fi

  if [[ ! -s "$staged_tmp" ]]; then
    rm -f "$staged_tmp"
    exit 0
  fi

  local exit_code=0
  local file

  while IFS= read -r -d '' file; do
    [[ -z "$file" ]] && continue

    if _matches_surface "$file" "$forbidden"; then
      echo "SURFACE VIOLATION: '${file}' is in FORBIDDEN surface" >&2
      exit_code=1
      continue
    fi

    # READONLY has precedence over EDITABLE
    if _matches_surface "$file" "$readonly_list"; then
      echo "SURFACE VIOLATION: '${file}' is in READONLY surface" >&2
      exit_code=1
      continue
    fi

    if ! _matches_surface "$file" "$editable"; then
      echo "SURFACE VIOLATION: '${file}' is not in any declared EDITABLE surface" >&2
      exit_code=1
    fi

  done < "$staged_tmp"

  rm -f "$staged_tmp"
  exit $exit_code
}

# ── Subcommand: context ───────────────────────────────────────────────────────
cmd_context() {
  local run_id=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --run-id) run_id="$2"; shift 2 ;;
      *) echo "ERROR: Unknown argument: $1" >&2; _usage ;;
    esac
  done

  if [[ -z "$run_id" ]]; then
    echo "ERROR: --run-id is required for context" >&2
    exit 1
  fi
  _check_run_id "$run_id"

  local surface_file="${EVO_DIR}/${run_id}/surface.json"
  if [[ ! -f "$surface_file" ]]; then
    echo "ERROR: No surface.json found for run '${run_id}' at ${surface_file}" >&2
    exit 1
  fi

  python3 - "$surface_file" <<'PYEOF'
import json, sys
d = json.load(open(sys.argv[1]))
editable  = ", ".join(d.get("editable", []))  or "(none)"
readonly  = ", ".join(d.get("readonly", []))  or "(none)"
forbidden = ", ".join(d.get("forbidden", [])) or "(none)"
print("## Superficie de edicion")
print(f"EDITABLE:  {editable}")
print(f"READ-ONLY: {readonly}")
print(f"FORBIDDEN: {forbidden}")
PYEOF
}

# ── Subcommand: list ──────────────────────────────────────────────────────────
cmd_list() {
  if [[ ! -d "$EVO_DIR" ]]; then
    echo "(no surfaces declared yet)"
    return
  fi

  local found=0
  local surface_file
  for surface_file in "${EVO_DIR}"/*/surface.json; do
    [[ -f "$surface_file" ]] || continue
    found=1
    local run_id declared_at
    # The path goes in as argv: a directory name under .evo is never Python source.
    run_id="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("run_id","?"))' "$surface_file")"
    declared_at="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("declared_at","?"))' "$surface_file")"
    printf '%s  %s\n' "$run_id" "$declared_at"
  done

  if [[ $found -eq 0 ]]; then
    echo "(no surfaces declared yet)"
  fi
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
SUBCMD="${1:-}"
[[ -z "$SUBCMD" ]] && _usage
shift

case "$SUBCMD" in
  declare) cmd_declare "$@" ;;
  verify)  cmd_verify  "$@" ;;
  context) cmd_context "$@" ;;
  list)    cmd_list    "$@" ;;
  *)
    echo "ERROR: Unknown subcommand: '${SUBCMD}'" >&2
    _usage
    ;;
esac
