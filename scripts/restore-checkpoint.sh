#!/usr/bin/env bash
set -euo pipefail
# restore-checkpoint.sh — Git stash checkpoint for high-radius operations

action="${1:-list}"
shift 2>/dev/null || true

# Por defecto, en el estado del usuario (no en un directorio compartido con nombre predecible).
checkpoint_file="${SAVIA_CHECKPOINT_FILE:-${XDG_STATE_HOME:-$HOME/.local/state}/savia/checkpoint.json}"
if [[ "$action" == "save" ]]; then mkdir -p "$(dirname "$checkpoint_file")"; fi

case "$action" in
  save)
    desc="${1:-checkpoint}"
    scope="${2:-}"
    echo "WARNING: This checkpoint does NOT cover: untracked files, external state, running processes, network effects."
    echo ""
    before=$(git rev-parse -q --verify refs/stash 2>/dev/null || true)
    if [[ -n "$scope" ]]; then
      git stash push -m "SAVIA-CHECKPOINT: $desc" -- "$scope"
    else
      git stash push -m "SAVIA-CHECKPOINT: $desc"
    fi
    after=$(git rev-parse -q --verify refs/stash 2>/dev/null || true)
    if [[ -z "$after" || "$after" == "$before" ]] \
       || [[ "$(git log -1 --format=%B "$after")" != *"SAVIA-CHECKPOINT: ${desc%%$'\n'*}"* ]]; then
      echo "ERROR: no se creó el stash del checkpoint (¿sin cambios que guardar?); no se escriben metadatos." >&2
      exit 1
    fi
    _CP_DESC="$desc" _CP_TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)" _CP_SHA="$after" \
      _CP_REF="$(git stash list -1 --format='%gd')" python3 -c '
import json, os, sys, tempfile
path = os.path.abspath(sys.argv[1])
fd, temp = tempfile.mkstemp(prefix=".savia-checkpoint-", dir=os.path.dirname(path))
try:
    with os.fdopen(fd, "w") as stream:
        json.dump({"description": os.environ["_CP_DESC"], "timestamp": os.environ["_CP_TS"],
                   "stash_ref": os.environ["_CP_REF"], "stash_sha": os.environ["_CP_SHA"]}, stream)
        stream.write("\n")
    os.replace(temp, path)
finally:
    if os.path.exists(temp):
        os.unlink(temp)
' "$checkpoint_file"
    echo "Checkpoint saved: $desc"
    ;;
  restore)
    # Restaura el stash exacto del checkpoint, nunca el de arriba por defecto (puede ser ajeno).
    ref=$(git stash list --format='%gd %s' | grep -m1 "SAVIA-CHECKPOINT:" | cut -d' ' -f1 || true)
    if [[ -z "$ref" ]]; then
      echo "No checkpoints found."
      exit 2
    fi
    # Sin registro legible no se adivina cuál restaurar: se falla sin tocar nada.
    want=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['stash_sha'])" "$checkpoint_file" 2>/dev/null) || want=""
    if [[ ! "$want" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
      echo "ERROR: registro ausente, malformado o sin stash_sha válido: $checkpoint_file; no se restaura nada." >&2
      echo "Consulta los checkpoints con 'restore-checkpoint.sh list' y aplica el que quieras con 'git stash apply --index stash@{N}'." >&2
      exit 1
    fi
    ref=""
    while read -r gd sha; do
      [[ "$sha" == "$want" ]] && { ref="$gd"; break; }
    done < <(git stash list --format='%gd %H')
    if [[ -z "$ref" ]]; then
      echo "ERROR: el stash registrado en $checkpoint_file ya no existe; no se restaura nada. Ver 'restore-checkpoint.sh list'." >&2
      exit 1
    fi
    git stash pop --index "$ref"
    if [[ "${1:-}" == "--verify" ]]; then
      if git diff --exit-code HEAD >/dev/null 2>&1; then
        echo "VERIFIED: working tree matches HEAD after restore."
      else
        echo "WARNING: working tree differs from HEAD after restore."
        exit 1
      fi
    fi
    rm -f "$checkpoint_file"
    ;;
  list)
    git stash list | grep "SAVIA-CHECKPOINT:" || echo "No checkpoints."
    ;;
  *)
    echo "Usage: restore-checkpoint.sh {save|restore|list} [args...]"
    exit 2
    ;;
esac
