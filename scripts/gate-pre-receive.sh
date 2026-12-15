#!/usr/bin/env bash
# scripts/gate-pre-receive.sh — SE-255
# Instalado como pre-receive en el bare repo del gate. Rechaza (antes de
# actualizar ninguna ref) lo que post-receive no puede revertir:
#   - borrado de ramas (el upstream se quedaría con la suya)
#   - actualizaciones no fast-forward (el reenvío no debe reescribir historia)
set -euo pipefail

ZERO="0000000000000000000000000000000000000000"
rc=0

while read -r old_sha new_sha ref; do
  [[ "$ref" =~ ^refs/heads/ ]] || continue
  if [[ "$new_sha" == "$ZERO" ]]; then
    echo "GATE REJECTED: borrar $ref no está permitido en el gate" >&2
    rc=1
    continue
  fi
  if [[ "$old_sha" != "$ZERO" ]] && ! git merge-base --is-ancestor "$old_sha" "$new_sha" 2>/dev/null; then
    echo "GATE REJECTED: $ref no es fast-forward (reescritura de historia)" >&2
    rc=1
  fi
done

exit "$rc"
