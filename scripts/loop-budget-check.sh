#!/usr/bin/env bash
# scripts/loop-budget-check.sh
# SE-228 Slice 4 — Loop budget gate with kill switch
# Ref: docs/rules/domain/loop-budget-schema.md
#
# Usage:
#   loop-budget-check.sh --skill <name> [--report] [--dry-run]
#   loop-budget-check.sh --skill <name> --update-tokens N [--dry-run]
#
# Exit codes:
#   0 — budget OK (or --report/--help)
#   1 — budget exceeded / kill condition triggered / weekend pause
#   2 — usage error (missing required args)

set -uo pipefail

# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
SCRIPT_NAME="$(basename "$0")"
PROJECT_ROOT="${PROJECT_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
LOOP_BUDGET_DIR="${LOOP_BUDGET_DIR:-$PROJECT_ROOT/output/loop-budget}"

SKILL=""
GOAL_SESSION=""
DO_REPORT=false
DO_UPDATE_TOKENS=false
UPDATE_TOKENS_N=0
DRY_RUN=false

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
usage() {
  cat >&2 <<EOF
Usage:
  $SCRIPT_NAME --skill <name> [--report] [--dry-run]
  $SCRIPT_NAME --skill <name> --update-tokens N [--dry-run]
  $SCRIPT_NAME --help

Options:
  --skill <name>       Skill name; reads LOOP_BUDGET_DIR/<name>/loop-budget.md
  --report             Print budget summary and exit 0
  --update-tokens N    Add N tokens to tokens_used_today (resets counter if new day)
  --dry-run            Show what would happen without writing changes
  --help               Show this message and exit 0

Environment:
  LOOP_BUDGET_DIR      Override base directory (default: \$PROJECT_ROOT/output/loop-budget)
  PROJECT_ROOT         Repository root (auto-detected if not set)

Exit codes:
  0  Budget OK
  1  Budget exceeded / kill condition / weekend pause
  2  Usage error
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
info() { echo "$*"; }

# Guard único de escritura (rediseño r3 aud4). Idéntico en loop-run-log.sh,
# loop-state-init.sh y loop-state-prune.sh (un test lo verifica). Rechaza, con exit 1,
# un symlink en la base (con o sin barra final), en cada ancestro de la base dentro
# de la raíz del proyecto (p. ej. output/) o, si la base es externa, hasta «/»,
# en el directorio de la skill y en el
# fichero destino. Todo punto que cree, escriba o trunque estado pasa por aquí.
loop_guard_write() {
  local base="$1" skill="$2" fname="$3" root="$4" p
  while [[ "$base" == */ && "$base" != "/" ]]; do base="${base%/}"; done
  for p in "$base" "$base/$skill" "$base/$skill/$fname"; do
    if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
  done
  [[ "$base" == /* ]] || base="$PWD/$base"
  p="$base"
  if [[ "$base" == "$root"/* ]]; then
    # Base dentro del proyecto: ancestros hasta la raíz (la raíz puede colgar de un symlink legítimo).
    while [[ "$p" == "$root"/* ]]; do
      p="$(dirname "$p")"
      if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
    done
  else
    # Base personalizada fuera del proyecto: todos los ancestros hasta «/».
    while [[ "$p" != "/" && "$p" != "." ]]; do
      p="$(dirname "$p")"
      if [[ -L "$p" ]]; then echo "ERROR: ruta de estado es un symlink: $p" >&2; exit 1; fi
    done
  fi
}

# Cerrojo exclusivo por skill durante todo el ciclo leer → calcular → escribir.
# Se bloquea el descriptor del propio directorio (sin fichero de cerrojo).
lock_skill() {
  exec 9< "$1" || die "cannot open $1 for locking"
  if command -v flock >/dev/null 2>&1; then
    flock -w 30 9 || die "budget lock timeout for $1"
  else
    python3 -c 'import fcntl; fcntl.flock(9, fcntl.LOCK_EX)' 2>/dev/null \
      || die "no locking available (needs flock or python3 fcntl)"
  fi
}

# Parse a scalar YAML value from a loop-budget.md file
# parse_field <file> <field_name>
parse_field() {
  local file="$1"
  local field="$2"
  grep -m1 "^${field}:" "$file" 2>/dev/null \
    | sed 's/^[^:]*:[[:space:]]*//' \
    | tr -d '"' \
    | tr -d "'"
}

# set_field <file> <field> <value>: sustituye las líneas que empiezan por
# «<field>:» por «<field>: <value>». Clase L4: el valor viaja por ENVIRON y no
# entra en ningún programa sed/awk; se reescribe conservando permisos.
set_field() {
  local file="$1" tmp
  tmp="$(mktemp "${file}.XXXXXX")" || die "cannot create temp file next to $file"
  if SF_KEY="$2:" SF_LINE="$2: $3" awk '
      BEGIN { k = ENVIRON["SF_KEY"]; v = ENVIRON["SF_LINE"] }
      { if (index($0, k) == 1) print v; else print }' "$file" > "$tmp"; then
    cat "$tmp" > "$file"; rm -f "$tmp"
  else
    rm -f "$tmp"; die "cannot update $2 in $file"
  fi
}

# Check if a kill_if condition is present in the file
has_kill_condition() {
  local file="$1"
  local condition="$2"
  grep -q "^[[:space:]]*-[[:space:]]*${condition}" "$file" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
if [[ $# -eq 0 ]]; then
  usage
  exit 2
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skill)
      [[ -z "${2:-}" ]] && { echo "ERROR: --skill requires a value" >&2; exit 2; }
      SKILL="$2"; shift 2 ;;
    --report)
      DO_REPORT=true; shift ;;
    --update-tokens)
      [[ -z "${2:-}" ]] && { echo "ERROR: --update-tokens requires a numeric value" >&2; exit 2; }
      DO_UPDATE_TOKENS=true
      UPDATE_TOKENS_N="$2"
      [[ "$UPDATE_TOKENS_N" =~ ^0*[0-9]{1,15}$ ]] || { echo "ERROR: --update-tokens requires a non-negative integer (max 15 digits)" >&2; exit 2; }
      shift 2 ;;
    --dry-run)
      DRY_RUN=true; shift ;;
    --goal)
      [[ -z "${2:-}" ]] && { echo "ERROR: --goal requires a session value" >&2; exit 2; }
      GOAL_SESSION="$2"; shift 2 ;;
    --help|-h)
      usage; exit 0 ;;
    *)
      echo "ERROR: Unknown argument: $1" >&2; exit 2 ;;
  esac
done

# --skill is required for all operations
if [[ -z "$SKILL" ]]; then
  echo "ERROR: --skill is required" >&2
  usage
  exit 2
fi

# ---------------------------------------------------------------------------
# Load budget file
# ---------------------------------------------------------------------------
[[ "$SKILL" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$SKILL" != *..* ]] || die "invalid --skill name (allowed: letters, digits, . _ -; no '..' or '/')"
BUDGET_FILE="$LOOP_BUDGET_DIR/$SKILL/loop-budget.md"

# Ni lectura ni escritura a través de symlinks (base, ancestros, skill, ficheros).
loop_guard_write "$LOOP_BUDGET_DIR" "$SKILL" loop-budget.md "$PROJECT_ROOT"
loop_guard_write "$LOOP_BUDGET_DIR" "$SKILL" .loop-ci-red-streak "$PROJECT_ROOT"

if [[ ! -f "$BUDGET_FILE" ]]; then
  die "Budget file not found: $BUDGET_FILE"
fi
lock_skill "$LOOP_BUDGET_DIR/$SKILL"

DAILY_TOKEN_CAP="$(parse_field "$BUDGET_FILE" "daily_token_cap")"
TOKENS_USED_TODAY="$(parse_field "$BUDGET_FILE" "tokens_used_today")"
PAUSE_ON_WEEKEND="$(parse_field "$BUDGET_FILE" "pause_on_weekend")"
LAST_RESET="$(parse_field "$BUDGET_FILE" "last_reset")"

# Fallo cerrado: un tope o un total ausente o vacío no equivale a 0 (0 = ilimitado)
[[ -n "$DAILY_TOKEN_CAP" ]] || die "daily_token_cap missing or empty in $BUDGET_FILE (use 0 explicitly for unlimited)"
[[ -n "$TOKENS_USED_TODAY" ]] || die "tokens_used_today missing or empty in $BUDGET_FILE"
# Provide safe defaults for the optional fields
PAUSE_ON_WEEKEND="${PAUSE_ON_WEEKEND:-false}"
LAST_RESET="${LAST_RESET:-}"

# Fallo cerrado: un tope o un total que no sea entero no se evalúa (exit 1)
# y un valor de más de 15 cifras significativas tampoco: la aritmética de Bash
# desborda en silencio (2^64 vale 0) y falsearía el presupuesto.
[[ "$DAILY_TOKEN_CAP" =~ ^0*[0-9]{1,15}$ ]] || die "daily_token_cap is not a non-negative integer (max 15 digits) in $BUDGET_FILE"
[[ "$TOKENS_USED_TODAY" =~ ^0*[0-9]{1,15}$ ]] || die "tokens_used_today is not a non-negative integer (max 15 digits) in $BUDGET_FILE"
DAILY_TOKEN_CAP=$((10#$DAILY_TOKEN_CAP))
TOKENS_USED_TODAY=$((10#$TOKENS_USED_TODAY))

TODAY="$(date +%Y-%m-%d)"
[[ "$TODAY" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "unexpected date format: $TODAY"

# ---------------------------------------------------------------------------
# --update-tokens: reset if new day, then increment
# ---------------------------------------------------------------------------
if [[ "$DO_UPDATE_TOKENS" == true ]]; then
  if [[ "$LAST_RESET" != "$TODAY" ]]; then
    # New day — reset counter
    if [[ "$DRY_RUN" == true ]]; then
      info "DRY-RUN: would reset tokens_used_today=0, last_reset=$TODAY (was: last_reset=$LAST_RESET, tokens=$TOKENS_USED_TODAY)"
    else
      set_field "$BUDGET_FILE" tokens_used_today 0
      set_field "$BUDGET_FILE" last_reset "\"$TODAY\""
    fi
    TOKENS_USED_TODAY=0
    LAST_RESET="$TODAY"
  fi

  NEW_TOTAL=$(( TOKENS_USED_TODAY + 10#$UPDATE_TOKENS_N ))
  # Cada sumando < 10^15: la suma cabe de sobra en 63 bits; se acota el total también
  (( NEW_TOTAL <= 999999999999999 )) || die "tokens_used_today would exceed 999999999999999"

  if [[ "$DRY_RUN" == true ]]; then
    info "DRY-RUN: would update tokens_used_today from $TOKENS_USED_TODAY to $NEW_TOTAL"
  else
    set_field "$BUDGET_FILE" tokens_used_today "$NEW_TOTAL"
    set_field "$BUDGET_FILE" last_reset "\"$TODAY\""
    info "TOKENS UPDATED: $TOKENS_USED_TODAY -> $NEW_TOTAL (cap: $DAILY_TOKEN_CAP)"
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Handle new day: reset counter before cap check
# ---------------------------------------------------------------------------
if [[ -n "$LAST_RESET" && "$LAST_RESET" != "$TODAY" ]]; then
  if [[ "$DRY_RUN" == false ]]; then
    set_field "$BUDGET_FILE" tokens_used_today 0
    set_field "$BUDGET_FILE" last_reset "\"$TODAY\""
  fi
  TOKENS_USED_TODAY=0
fi

# ---------------------------------------------------------------------------
# Kill condition: ci_red_3d
# ---------------------------------------------------------------------------
if has_kill_condition "$BUDGET_FILE" "ci_red_3d"; then
  CI_STREAK_FILE="$LOOP_BUDGET_DIR/$SKILL/.loop-ci-red-streak"
  if [[ -f "$CI_STREAK_FILE" ]]; then
    CI_STREAK="$(cat "$CI_STREAK_FILE" 2>/dev/null | tr -d '[:space:]')"
    CI_STREAK="${CI_STREAK:-0}"
    # Racha ilegible: fallo cerrado, igual que una racha agotada
    [[ "$CI_STREAK" =~ ^[0-9]+$ ]] || { info "KILL: ci_red_3d streak file is not an integer"; exit 1; }
    if [[ "$CI_STREAK" -ge 3 ]]; then
      info "KILL: ci_red_3d triggered — CI red for ${CI_STREAK} consecutive days"
      exit 1
    fi
  fi
fi

# ---------------------------------------------------------------------------
# Kill condition: weekend pause
# ---------------------------------------------------------------------------
if [[ "$PAUSE_ON_WEEKEND" == "true" ]]; then
  DAY_OF_WEEK="$(date +%u)"   # 1=Mon … 6=Sat 7=Sun
  if [[ "$DAY_OF_WEEK" -ge 6 ]]; then
    info "PAUSED: weekend"
    exit 1
  fi
fi

# ---------------------------------------------------------------------------
# Kill condition: daily token cap
# ---------------------------------------------------------------------------
OVER_BUDGET=false
if [[ "$DAILY_TOKEN_CAP" -gt 0 ]] && [[ "$TOKENS_USED_TODAY" -ge "$DAILY_TOKEN_CAP" ]]; then
  OVER_BUDGET=true
fi

# ---------------------------------------------------------------------------
# SE-326 S4: goal round-cap integration (--goal <session>)
# ---------------------------------------------------------------------------
# Si el goal activo está bloqueado por round-cap, el run no debe avanzar (exit 1,
# misma señal que un kill condition). Reporta el cap del goal cuando aplica.
if [[ -n "$GOAL_SESSION" ]]; then
  GOAL_SERVICE="${PROJECT_ROOT}/scripts/goal-service.sh"
  # Fallo cerrado: con --goal, un servicio ausente, un fallo de consulta o una
  # respuesta que no sea JSON con ok:true no se interpretan como «sin goal».
  [[ -x "$GOAL_SERVICE" ]] || die "goal-service.sh not available for --goal $GOAL_SESSION"
  GOAL_JSON="$(bash "$GOAL_SERVICE" "$GOAL_SESSION" get 2>/dev/null)" \
    || die "goal-service query failed for --goal $GOAL_SESSION"
  GOAL_PARSED="$(printf '%s' "$GOAL_JSON" | python3 -c "
import json,sys
d=json.load(sys.stdin)
if d.get('ok') is not True:
    sys.exit(1)
g=d.get('goal')
if not g:
    print('none none none')
else:
    print(g.get('phase') or 'none', g.get('max_goal_rounds') or 'none', (g.get('blocked_reason') or {}).get('code') or 'none')
" 2>/dev/null)" || die "goal-service returned invalid or non-ok response for --goal $GOAL_SESSION"
  read -r GOAL_PHASE GOAL_CAP GOAL_CODE <<< "$GOAL_PARSED"
  if [[ "$GOAL_PHASE" == "blocked" && "$GOAL_CODE" == "round-cap-reached" ]]; then
    info "KILL: goal round-cap reached (max_goal_rounds=$GOAL_CAP) — run blocked por goal (SE-326 S4)"
    exit 1
  fi
  if [[ "$GOAL_PHASE" == "active" && "$GOAL_CAP" != "none" ]]; then
    info "GOAL ROUND CAP: max_goal_rounds=$GOAL_CAP (cap del goal)"
  fi
fi

# ---------------------------------------------------------------------------
# --report
# ---------------------------------------------------------------------------
if [[ "$DO_REPORT" == true ]]; then
  if [[ "$OVER_BUDGET" == true ]]; then
    info "BUDGET EXCEEDED: tokens_used_today=$TOKENS_USED_TODAY >= daily_token_cap=$DAILY_TOKEN_CAP"
  else
    if [[ "$DAILY_TOKEN_CAP" -eq 0 ]]; then
      info "BUDGET OK: $TOKENS_USED_TODAY/unlimited tokens used"
    else
      info "BUDGET OK: $TOKENS_USED_TODAY/$DAILY_TOKEN_CAP tokens used"
    fi
  fi
  exit 0
fi

# ---------------------------------------------------------------------------
# Gate check (default action)
# ---------------------------------------------------------------------------
if [[ "$OVER_BUDGET" == true ]]; then
  info "BUDGET EXCEEDED: tokens_used_today=$TOKENS_USED_TODAY >= daily_token_cap=$DAILY_TOKEN_CAP"
  exit 1
fi

# All checks passed
if [[ "$DAILY_TOKEN_CAP" -eq 0 ]]; then
  info "BUDGET OK: $TOKENS_USED_TODAY/unlimited tokens used"
else
  info "BUDGET OK: $TOKENS_USED_TODAY/$DAILY_TOKEN_CAP tokens used"
fi
exit 0
