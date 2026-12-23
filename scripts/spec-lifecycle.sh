#!/usr/bin/env bash
# spec-lifecycle.sh — SE-222 S1: spec status transitions + append-only log (LOG.d/ fragments, SE-500 S1)
set -uo pipefail
#
# Helper to change the `status:` field of a spec and record the lifecycle
# transition as a fragment docs/propuestas/LOG.d/SE-NNN-STATUS.md (SE-500 S1);
#
# LOG.md (consolidated base + LOG.d/ fragments) captures the conceptual history:
# - When a spec was proposed
# - When it was implemented (or discarded)
# - Why (one-line rationale)
#
# This complements:
# - CHANGELOG.md (repo-wide, code changes)
# - git log (commits, but no conceptual narrative)
# - spec-status-normalize.sh (bulk normalization)
#
# Usage:
#   bash scripts/spec-lifecycle.sh --spec docs/propuestas/SE-XXX.md \
#                                  --status IMPLEMENTED \
#                                  --note "Implementado en PR #850"
#
#   bash scripts/spec-lifecycle.sh --bootstrap   # Generate LOG.md from
#                                                 # last 10 specs as seed.
#
# Exit codes:
#   0 — success
#   1 — invalid arguments / spec not found / invalid status
#   2 — usage error
#
# Ref: SE-222 S1 OKF Adoptable Patterns (log.md convention)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROPUESTAS_DIR="${PROPUESTAS_DIR_OVERRIDE:-$PROJECT_ROOT/docs/propuestas}"
LOG_FILE="${LOG_FILE_OVERRIDE:-$PROPUESTAS_DIR/LOG.md}"   # base consolidada (solo --bootstrap)
# Fragmentos (SE-500 S1): LOG.d/ vive junto a LOG.md, así que quien aísla LOG.md
# con LOG_FILE_OVERRIDE aísla también los fragmentos.
LOG_DIR="${LOG_DIR_OVERRIDE:-$(dirname "$LOG_FILE")/LOG.d}"

# Canonical statuses (uppercase): los mismos que acepta roadmap.sh validate (comprobación 2)
# y el nombre de los fragmentos de LOG.d (SE-500 S1).
CANONICAL_STATUSES="IDEA PROPOSED APPROVED IMPLEMENTING IMPLEMENTED REJECTED SUPERSEDED DEFERRED RETIRED"

# Transiciones permitidas (origen:destinos). Cualquier otra se rechaza (fail-closed).
# APPROVED solo es alcanzable desde PROPOSED/DEFERRED/IMPLEMENTING y exige --approval-signature.
ALLOWED_TRANSITIONS="
IDEA:PROPOSED,REJECTED,DEFERRED,RETIRED
PROPOSED:APPROVED,REJECTED,DEFERRED,SUPERSEDED,RETIRED
APPROVED:IMPLEMENTING,IMPLEMENTED,DEFERRED,SUPERSEDED,REJECTED,RETIRED
IMPLEMENTING:APPROVED,IMPLEMENTED,DEFERRED,SUPERSEDED,REJECTED,RETIRED
IMPLEMENTED:SUPERSEDED,RETIRED
REJECTED:PROPOSED,RETIRED
DEFERRED:PROPOSED,APPROVED,REJECTED,SUPERSEDED,RETIRED
SUPERSEDED:RETIRED
RETIRED:
"

SPEC=""
NEW_STATUS=""
NOTE=""
APPROVED_BY=""
APPROVAL_SIG=""
BOOTSTRAP=0
DRY_RUN=0
NO_TIMELINE=0  # deprecated no-op

usage() {
  cat <<EOF
Usage:
  $0 --spec <path> --status <STATUS> [--note "rationale"] --approval-signature SIGFILE [--approved-by WHO] [--dry-run] [--no-timeline]
  $0 --bootstrap [--dry-run]

Changes the status: field of a spec and records the lifecycle transition as a
fragment docs/propuestas/LOG.d/SE-NNN-STATUS.md (SE-500 S1; LOG.md is the
consolidated base and is only rewritten by roadmap.sh consolidate).

Options:
  --spec PATH       Path to spec file (e.g. docs/propuestas/SE-222.md)
  --status STATUS   New status (one of: $CANONICAL_STATUSES)
  --note TEXT       One-line rationale for the LOG.d entry (optional)
  --approval-signature F  Required for --status APPROVED: ssh-keygen -Y sign -n savia-spec-approval
                    over "savia-spec-approval\nspec_id=<ID>\nsha256=<sha256 of the spec file>\n",
                    verified against origin/main:config/spec-approval-signers
  --approved-by W   Optional; must equal the verified signer principal
  --bootstrap       Generate LOG.md from last 10 specs + git history (seed)
  --dry-run         Show what would happen, don't modify files
  --no-timeline     Deprecated no-op (the timeline entry was removed; kept so old callers do not fail)
  -h, --help        This help

Exit codes:
  0  Success
  1  Spec not found, invalid status, or write error
  2  Usage error (missing required args)

Ref: SE-222 S1 OKF Adoptable Patterns
Ref: SPEC-182 Bitemporal timeline frontmatter
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --spec)         SPEC="$2"; shift 2 ;;
    --status)       NEW_STATUS="$2"; shift 2 ;;
    --note)         NOTE="$2"; shift 2 ;;
    --approved-by)  APPROVED_BY="$2"; shift 2 ;;
    --approval-signature) APPROVAL_SIG="$2"; shift 2 ;;
    --bootstrap)    BOOTSTRAP=1; shift ;;
    --dry-run)      DRY_RUN=1; shift ;;
    --no-timeline)  NO_TIMELINE=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *) echo "ERROR: unknown arg '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

# --- Aprobación verificable (auditoría 6): firma ed25519 de la persona ------------
SIGNERS_REL="config/spec-approval-signers"
APPROVAL_NS="savia-spec-approval"
_APPROVAL_TMP=""
cleanup_approval() { [[ -n "$_APPROVAL_TMP" && -d "$_APPROVAL_TMP" ]] && find "$_APPROVAL_TMP" -delete 2>/dev/null; return 0; }
trap cleanup_approval EXIT
# Imprime el principal firmante si la firma es válida para este id y este contenido.
# Firmantes: siempre origin/main (una rama no se autoriza a sí misma); sin override
# por variable de firmantes: quien la controlase firmaría con su propia clave. PATH fijo
# de sistema y GIT_* limpias para que el llamante no redirija git ni ssh-keygen por ahí.
# Límite: esto NO es una frontera frente a quien controla la máquina (una función
# exportada o reescribir refs/remotes/origin/main en local lo sortean); la garantía
# tiene que darla la CI.
verify_approval() {
  local PATH="/usr/bin:/bin"
  local spec="$1" id="$2" sig="$3" signers msg principal sha
  [[ -f "$sig" && "$id" =~ ^[A-Za-z0-9-]+$ ]] || return 1
  # Se llama dentro de $(...): el trap EXIT del padre no ve la variable; limpiar aquí.
  _APPROVAL_TMP="$(mktemp -d)" || return 1
  trap 'cleanup_approval' RETURN
  signers="$_APPROVAL_TMP/signers"
  # GIT_DIR y compañía mandan sobre -C: sin limpiarlas, los firmantes saldrían de un repo ajeno.
  (
    for _v in $(compgen -e GIT_); do unset "$_v"; done
    git -C "$PROJECT_ROOT" cat-file blob "refs/remotes/origin/main:$SIGNERS_REL"
  ) > "$signers" 2>/dev/null || return 1
  sha="$(sha256sum "$spec" | cut -d' ' -f1)"
  msg="$_APPROVAL_TMP/msg"
  printf 'savia-spec-approval\nspec_id=%s\nsha256=%s\n' "$id" "$sha" > "$msg"
  principal="$(ssh-keygen -Y find-principals -f "$signers" -s "$sig" 2>/dev/null | head -1)"
  [[ -n "$principal" ]] || return 1
  ssh-keygen -Y verify -f "$signers" -I "$principal" -n "$APPROVAL_NS" -s "$sig" < "$msg" >/dev/null 2>&1 || return 1
  printf '%s' "$principal"
}

is_canonical_status() {
  local s="$1"
  for canonical in $CANONICAL_STATUSES; do
    [[ "$s" == "$canonical" ]] && return 0
  done
  return 1
}

is_allowed_transition() {
  local from="$1" to="$2" line targets t
  [[ -n "$from" ]] || return 1
  while IFS= read -r line; do
    [[ "${line%%:*}" == "$from" ]] || continue
    targets="${line#*:}"
    for t in ${targets//,/ }; do
      [[ "$t" == "$to" ]] && return 0
    done
  done <<< "$ALLOWED_TRANSITIONS"
  return 1
}

# El frontmatter es válido solo si abre en la línea 1 y cierra con otro `---`.
frontmatter_closed() {
  awk 'NR==1 { if ($0 != "---") exit 1; next } $0 == "---" { ok=1; exit } END { exit ok ? 0 : 1 }' "$1"
}

# El frontmatter debe ser YAML sintácticamente válido y un mapping (fail-closed:
# sin python3/PyYAML o ante cualquier error de parseo, devuelve 1).
frontmatter_valid_yaml() {
  python3 -I - "$1" <<'PY' 2>/dev/null
import sys
import yaml
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
end = next((i for i in range(1, len(lines)) if lines[i] == "---"), None)
if lines[0] != "---" or end is None:
    sys.exit(1)
data = yaml.safe_load("\n".join(lines[1:end]))
sys.exit(0 if isinstance(data, dict) else 1)
PY
}

# Número de líneas `status:` dentro del frontmatter.
count_status_fields() {
  awk '
    NR==1 { next }
    $0 == "---" { exit }
    /^status[[:space:]]*:/ { n++ }
    END { print n+0 }
  ' "$1"
}

# Extract YAML frontmatter field value from a spec file (solo frontmatter cerrado)
get_field() {
  local file="$1" field="$2"
  frontmatter_closed "$file" || return 0
  awk -v fld="$field" '
    NR==1 { in_fm=1; next }
    in_fm && /^---$/ { exit }
    in_fm && $0 ~ "^"fld"[[:space:]]*:" {
      sub("^"fld"[[:space:]]*:[[:space:]]*", "")
      print
      exit
    }
  ' "$file"
}

# SE-500 S1: la transición se escribe como fragmento docs/propuestas/LOG.d/SE-NNN-ESTADO.md
# (una entrada, sin editar LOG.md). La vista consolidada la calcula scripts/planning-view.py.
append_log_entry() {
  local date_str="$1" spec_id="$2" new_status="$3" title="$4" note="$5"
  local text="$title"
  [[ -n "$note" ]] && text="${text:+$text
}$note"
  python3 "$SCRIPT_DIR/planning-view.py" --root "$PROJECT_ROOT" log-entry "$spec_id" "$new_status" \
    --date "$date_str" --text "$text" --log-dir "$LOG_DIR"
}

# Update status: field in spec frontmatter
update_status() {
  local file="$1" new_status="$2"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Would update status: $new_status in $file"
    return 0
  fi
  if ! frontmatter_closed "$file"; then
    echo "ERROR: frontmatter sin cierre en $file (no update made)" >&2
    return 1
  fi
  local tmp
  tmp="$(mktemp)"
  local in_frontmatter=0 done=0
  while IFS= read -r line; do
    if [[ "$in_frontmatter" -eq 0 ]]; then
      if [[ "$line" == "---" ]]; then
        in_frontmatter=1
      fi
      printf '%s\n' "$line"
      continue
    fi
    if [[ "$in_frontmatter" -eq 1 && "$line" == "---" ]]; then
      in_frontmatter=2
      printf '%s\n' "$line"
      continue
    fi
    if [[ "$in_frontmatter" -eq 1 && "$done" -eq 0 && "$line" =~ ^status[[:space:]]*: ]]; then
      printf 'status: %s\n' "$new_status"
      done=1
    else
      printf '%s\n' "$line"
    fi
  done < "$file" > "$tmp"

  if [[ "$done" -eq 0 ]]; then
    echo "WARN: status: field not found in $file (no update made)" >&2
    rm -f "$tmp"
    return 1
  fi
  mv "$tmp" "$file"
}

# Bootstrap: generate LOG.md with seed entries from last 10 spec commits
bootstrap_log() {
  local date_str
  date_str="$(date +%Y-%m-%d)"
  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[DRY-RUN] Would create $LOG_FILE with seed from last 10 specs"
    return 0
  fi

  cat > "$LOG_FILE" <<HEADER
<!-- @generated/managed by scripts/spec-lifecycle.sh — append-only -->
<!-- Most recent entries at the top. Format: ## YYYY-MM-DD SPEC-ID STATUS -->
# Specs Lifecycle Log

> Conceptual history of specs in docs/propuestas/. Append-only.
> Each entry: date, spec ID, status transition, optional rationale.
> Ref: SE-222 S1 OKF Adoptable Patterns (log.md convention).

## ${date_str} LOG.md created (SE-222 S1)
Bootstrap entry — file created from this point forward.
New transitions appended at the top.

HEADER
  echo "Created $LOG_FILE"
  return 0
}

# ── Main ─────────────────────────────────────────────────────────────────

if [[ "$BOOTSTRAP" -eq 1 ]]; then
  bootstrap_log
  exit $?
fi

if [[ -z "$SPEC" || -z "$NEW_STATUS" ]]; then
  echo "ERROR: --spec and --status are required (or use --bootstrap)" >&2
  usage >&2
  exit 2
fi

if ! is_canonical_status "$NEW_STATUS"; then
  echo "ERROR: '$NEW_STATUS' is not a canonical status." >&2
  echo "Valid: $CANONICAL_STATUSES" >&2
  exit 1
fi

if [[ ! -f "$SPEC" ]]; then
  echo "ERROR: spec file not found: $SPEC" >&2
  exit 1
fi

# Confinamiento de ruta: una spec no puede ser un symlink ni contener
# segmentos '..' (evita escribir fuera de la spec indicada).
if [[ -L "$SPEC" || "/$SPEC/" == *"/../"* ]]; then
  echo "ERROR: spec path must not be a symlink nor contain '..': $SPEC" >&2
  exit 1
fi
# La ruta canónica (resolviendo symlinks intermedios) debe quedar dentro de propuestas.
SPEC_REAL="$(realpath -e -- "$SPEC" 2>/dev/null)" || { echo "ERROR: cannot resolve spec path: $SPEC" >&2; exit 1; }
PROP_REAL="$(realpath -e -- "$PROPUESTAS_DIR" 2>/dev/null)" || { echo "ERROR: propuestas dir not found: $PROPUESTAS_DIR" >&2; exit 1; }
SPECS_REAL="$(realpath -e -- "$(dirname "$PROP_REAL")/specs" 2>/dev/null || true)"
if [[ "$SPEC_REAL" != "$PROP_REAL"/* && ( -z "$SPECS_REAL" || "$SPEC_REAL" != "$SPECS_REAL"/* ) ]]; then
  echo "ERROR: spec resolves outside propuestas and specs dirs ($SPEC_REAL)" >&2
  exit 1
fi

# Extract spec_id and title from frontmatter
SPEC_ID="$(get_field "$SPEC" "spec_id")"
[[ -z "$SPEC_ID" ]] && SPEC_ID="$(basename "$SPEC" .md | sed -E 's/^(SE-[0-9]+|SPEC-[A-Z0-9]+-?[0-9]*).*/\1/')"
TITLE="$(get_field "$SPEC" "title")"
TITLE="${TITLE#\"}"; TITLE="${TITLE%\"}"  # strip surrounding quotes

OLD_STATUS="$(get_field "$SPEC" "status")"
DATE_STR="$(date +%Y-%m-%d)"

# SE-500 §Fragmentos: LOG.d solo admite nombres SE-NNN. Un id del espacio SE- mal
# formado es un error (fail-closed). Las specs heredadas fuera de ese espacio
# (SPEC-NNN, 168 en docs/propuestas) no están en el registro de planificación:
# cambian de estado y timeline, pero no generan entrada de LOG (ni en LOG.d ni
# en LOG.md, que solo cambia por consolidación, AC-5/AC-6).
WRITE_LOG=1
if [[ -z "$SPEC_ID" || "$SPEC_ID" == SE-* ]]; then
  if [[ ! "$SPEC_ID" =~ ^SE-[0-9]+$ ]]; then
    echo "ERROR: spec id '$SPEC_ID' no es SE-NNN: los fragmentos de LOG.d solo admiten SE-NNN" >&2
    exit 1
  fi
else
  WRITE_LOG=0
fi

# Estructura y transición: todo se valida antes de escribir nada (log incluido).
if ! frontmatter_closed "$SPEC"; then
  echo "ERROR: $SPEC no tiene frontmatter YAML cerrado (--- ... ---); spec sin cambios" >&2
  exit 1
fi
if ! frontmatter_valid_yaml "$SPEC"; then
  echo "ERROR: el frontmatter de $SPEC no es YAML válido (o no hay parser YAML); spec sin cambios" >&2
  exit 1
fi
STATUS_FIELDS="$(count_status_fields "$SPEC")"
if [[ "$STATUS_FIELDS" -ne 1 ]]; then
  echo "ERROR: $SPEC debe tener exactamente un status: en el frontmatter (hay $STATUS_FIELDS); spec sin cambios" >&2
  exit 1
fi
OLD_STATUS="${OLD_STATUS%%[[:space:]#]*}"
OLD_STATUS="${OLD_STATUS#\"}"; OLD_STATUS="${OLD_STATUS%\"}"
if ! is_canonical_status "$OLD_STATUS"; then
  echo "ERROR: estado actual '$OLD_STATUS' de $SPEC no es canónico; normalízalo antes de transicionar" >&2
  exit 1
fi
if ! is_allowed_transition "$OLD_STATUS" "$NEW_STATUS"; then
  echo "ERROR: transición $OLD_STATUS → $NEW_STATUS no permitida; spec sin cambios" >&2
  exit 1
fi
if [[ "$NEW_STATUS" == "APPROVED" ]]; then
  if [[ -z "$APPROVAL_SIG" ]]; then
    echo "ERROR: --status APPROVED exige --approval-signature (firma ed25519 de la persona que aprueba, namespace savia-spec-approval); un nombre en --approved-by no es evidencia; spec sin cambios" >&2
    exit 1
  fi
  if ! APPROVER="$(verify_approval "$SPEC" "$SPEC_ID" "$APPROVAL_SIG")"; then
    echo "ERROR: firma de aprobación no válida para $SPEC_ID (clave no listada en origin/main:$SIGNERS_REL, namespace o contenido distinto); la IA no autoaprueba (Rule 8); spec sin cambios" >&2
    exit 1
  fi
  if [[ -n "$APPROVED_BY" && "$APPROVED_BY" != "$APPROVER" ]]; then
    echo "ERROR: --approved-by '$APPROVED_BY' no coincide con el firmante verificado '$APPROVER'; spec sin cambios" >&2
    exit 1
  fi
  NOTE="${NOTE:+$NOTE · }Aprobada por: $APPROVER (firma verificada)"
fi

# Apply changes
if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "[DRY-RUN] Would change status: $OLD_STATUS → $NEW_STATUS in $SPEC"
  if [[ "$WRITE_LOG" -eq 1 ]]; then
    echo "[DRY-RUN] Would write $LOG_DIR/$SPEC_ID-$NEW_STATUS.md:"
    echo "  ## $DATE_STR $SPEC_ID $NEW_STATUS"
    [[ -n "$TITLE" ]] && echo "  $TITLE"
    [[ -n "$NOTE" ]] && echo "  $NOTE"
  else
    echo "[DRY-RUN] No LOG entry: '$SPEC_ID' is a legacy id outside the SE-NNN registry"
  fi
  exit 0
fi

if [[ "$WRITE_LOG" -eq 1 ]]; then
  LOGGED=$(append_log_entry "$DATE_STR" "$SPEC_ID" "$NEW_STATUS" "$TITLE" "$NOTE") || {
    echo "ERROR: no se pudo escribir la entrada en $LOG_DIR; spec sin cambios" >&2
    exit 1
  }
fi
if ! update_status "$SPEC" "$NEW_STATUS"; then
  echo "ERROR: no se pudo actualizar el estado de $SPEC" >&2
  exit 1
fi

echo "Updated: $SPEC ($OLD_STATUS → $NEW_STATUS)"
if [[ "$WRITE_LOG" -eq 1 ]]; then
  echo "Logged:  $LOGGED"
else
  echo "WARN: '$SPEC_ID' es un id heredado fuera del registro SE-NNN: sin entrada de LOG (SE-500)" >&2
fi
