#!/usr/bin/env bash
# learning-rollback.sh — SCL-001 S2: rollback instantáneo de una entrada del sustrato
#
# Deshace la activación (o última transición) de una learning proposal o entrada
# de criterio/memoria/skill a su estado anterior, vía git, dejando:
#   - el sustrato idéntico al estado previo (diff vacío salvo registro),
#   - un registro auditable del motivo y del p_consistent antes/después.
#
# No es un `git revert` manual del operador: es un comando que registra POR QUÉ
# se revirtió (feedback para el bucle). Reversible por diseño (CRIT-022).
#
# Usage:
#   learning-rollback.sh --file <path> --reason <motivo> \
#     [--p-before <L>] [--p-after <L>] [--ledger <path>] [--no-git]
#
# Exit codes: 0 ok, 2 usage, 3 file missing/unchanged,
#             6 rollback aplicado pero sin registro escrito
#
# Ref: docs/specs/SCL-001-aprendizaje-continuo.spec.md (S2, AC-2.3)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

FILE=""
REASON=""
P_BEFORE=""
P_AFTER=""
LEDGER="${SCL_LEDGER:-$ROOT/output/learning-loop/rollback.jsonl}"
NO_GIT=false

usage() {
  sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --file) FILE="$2"; shift 2 ;;
    --reason) REASON="$2"; shift 2 ;;
    --p-before) P_BEFORE="$2"; shift 2 ;;
    --p-after) P_AFTER="$2"; shift 2 ;;
    --ledger) LEDGER="$2"; shift 2 ;;
    --no-git) NO_GIT=true; shift ;;
    -h|--help) usage ;;
    *) shift ;;
  esac
done

[[ -z "$FILE" || -z "$REASON" ]] && usage
case "$REASON" in
  *$'\n'*|*$'\r'*) echo "ERROR: --reason must be a single line (no newlines)" >&2; exit 2 ;;
esac
[[ -f "$FILE" ]] || { echo "ERROR: file not found: $FILE" >&2; exit 3; }

# ── Find git repo (or use --no-git for isolated tests) ──
GIT_ROOT=""
if ! $NO_GIT; then
  GIT_ROOT="$(git -C "$(dirname "$FILE")" rev-parse --show-toplevel 2>/dev/null || echo "")"
fi

ID=$(grep -m1 '^id: ' "$FILE" | sed 's/^id: //' || basename "$FILE" .md)

if [[ -n "$GIT_ROOT" ]]; then
  REL="${FILE#"$GIT_ROOT"/}"
  # Does the file have uncommitted changes? If yes, discard them (rollback = restore HEAD state).
  if git -C "$GIT_ROOT" status --porcelain -- "$REL" 2>/dev/null | grep -q '^ M\|^M '; then
    PREV=$(git -C "$GIT_ROOT" show HEAD:"$REL" 2>/dev/null)
    git -C "$GIT_ROOT" checkout -- "$REL" 2>/dev/null || { echo "ERROR: git checkout failed" >&2; exit 3; }
    CURRENT=$(cat "$FILE")
    if [[ -z "$PREV" ]]; then
      # File added but not committed — remove it entirely (rollback = delete uncommitted artifact)
      rm -f "$FILE"
    fi
  else
    echo "NOOP: file unchanged vs git HEAD — nothing to roll back" >&2
  fi
else
  # No git: emulate rollback by restoring lifecycle to proposed + tombstone (test path)
  if ! grep -q '^lifecycle:' "$FILE"; then
    echo "ERROR: no lifecycle field and no git — cannot roll back" >&2
    exit 3
  fi
  # El motivo es dato del usuario: se pasa como argumento a Python, nunca como programa de sed.
  python3 -I - "$FILE" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$REASON" <<'PY' || { echo "ERROR: rollback edit failed" >&2; exit 3; }
import os, sys, tempfile
path, ts, reason = sys.argv[1:4]
with open(path, encoding="utf-8", errors="surrogateescape") as fh:
    lines = fh.read().split("\n")
out = []
for line in lines:
    if line.startswith("tombstone:"):
        continue
    # Igual que el sed original: la sustitución solo aplica a "lifecycle: " (con espacio),
    # pero el tombstone se añade tras cualquier línea que empiece por "lifecycle:".
    if line.startswith("lifecycle: "):
        line = "lifecycle: proposed"
    elif line.startswith("provenance: "):
        line = "provenance: INFERRED"
    out.append(line)
    if line.startswith("lifecycle:"):
        out.append("tombstone: rolled-back %s — %s" % (ts, reason))
# Se codifica todo antes de abrir y se reemplaza de forma atómica: un fallo nunca trunca el fichero.
data = "\n".join(out).encode("utf-8", errors="surrogateescape")
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)), prefix=".rollback-")
try:
    with os.fdopen(fd, "wb") as fh:
        fh.write(data)
    os.chmod(tmp, os.stat(path).st_mode & 0o7777)
    os.replace(tmp, path)
except BaseException:
    if os.path.exists(tmp):
        os.unlink(tmp)
    raise
PY
fi

# ── Record rollback (feedback for the loop) ──
# La fila la codifica python3 con los valores como argumentos: nada se concatena en JSON.
# Si no se puede escribir, el rollback ya está aplicado pero no se informa éxito.
if ! { mkdir -p "$(dirname "$LEDGER")" && python3 -I - "$LEDGER" "$ID" "$REASON" "$P_BEFORE" "$P_AFTER" <<'PY'
import json, sys, time
led, lid, reason, pb, pa = sys.argv[1:6]
d = {"id": lid, "event": "rollback", "reason": reason,
     "p_consistent_before": pb, "p_consistent_after": pa,
     "ts": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "actor": "agent"}
with open(led, "a", encoding="utf-8", errors="replace") as f:
    f.write(json.dumps(d, ensure_ascii=False, separators=(",", ":")) + "\n")
PY
} 2>/dev/null; then
  echo "ERROR [learning-rollback]: rollback aplicado a $FILE pero no se pudo escribir el registro $LEDGER" >&2
  exit 6
fi

echo "ROLLBACK: $ID — $REASON"
exit 0
