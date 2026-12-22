#!/usr/bin/env bash
# SE-387 C/F4 — Durable orchestration checkpoint (local, ~/.savia/checkpoints/).
set -uo pipefail
DIR="${SAVIA_CHECKPOINTS:-$HOME/.savia/checkpoints}"
mkdir -p "$DIR" || { echo "ERROR: no se pudo crear $DIR" >&2; exit 1; }
CMD="${1:-}"; RUN="${2:-}"
case "$CMD" in
  init|update|status)
    # RUN es un único segmento: sin '/', sin '..', sin caracteres raros.
    if [[ ! "$RUN" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$RUN" == *..* ]]; then
      echo "ERROR: run_id inválido: '$RUN'" >&2; exit 1
    fi ;;
esac
F="$DIR/$RUN.json"
# El destino nunca es un enlace simbólico (ni colgante): escribiría fuera de $DIR.
if [[ -L "$F" ]]; then
  echo "ERROR: $F es un enlace simbólico; se rechaza" >&2; exit 1
fi
case "$CMD" in
  init)
    python3 -c "
import json, os, sys, tempfile
f, run, spec, ts = sys.argv[1:5]
x = {'run_id': run, 'spec_id': spec, 'current_slice': '', 'completed_steps': [], 'pending_steps': [],
     'artifact_refs': [], 'receipts': [], 'budget': {}, 'retry_count': 0, 'last_safe_checkpoint': ts}
# Temporal 0600 y rename: no se escribe a través de un symlink ni de un hardlink.
fd, tmp = tempfile.mkstemp(prefix='.checkpoint-', dir=os.path.dirname(f))
try:
    with os.fdopen(fd, 'w') as fh:
        json.dump(x, fh)
        fh.write('\\n')
    os.replace(tmp, f)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
" "$F" "$RUN" "${3:-}" "$(date -u +%FT%TZ)" || { echo "ERROR: no se pudo escribir $F" >&2; exit 1; }
    echo "checkpoint init: $F" ;;
  update)
    python3 -c "
import json, os, sys, tempfile
f, s, st, d = sys.argv[1:5]
with os.fdopen(os.open(f, os.O_RDONLY | os.O_NOFOLLOW)) as fh:
    x = json.load(fh)
if st == 'done' and s not in x['completed_steps']: x['completed_steps'].append(s)
if st == 'pending' and s not in x['pending_steps']: x['pending_steps'].append(s)
x['last_safe_checkpoint'] = d or x['last_safe_checkpoint']
fd, tmp = tempfile.mkstemp(prefix='.checkpoint-', dir=os.path.dirname(f))
try:
    with os.fdopen(fd, 'w') as fh:
        json.dump(x, fh, indent=2)
    os.replace(tmp, f)
finally:
    if os.path.exists(tmp):
        os.unlink(tmp)
print('checkpoint update', s, st)
" "$F" "${3:-}" "${4:-}" "${5:-}"
    exit $?
    ;;
  status)
    if [[ -f "$F" ]]; then
      jq -r '"run=\(.run_id) done=\(.completed_steps|join(",")) retry=\(.retry_count)"' "$F"
      exit $?
    else echo "sin checkpoint $RUN"; exit 1; fi ;;
  *) echo "uso: checkpoint.sh init|update|status <run_id>"; exit 1 ;;
esac
