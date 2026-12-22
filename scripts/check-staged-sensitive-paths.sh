#!/usr/bin/env bash
# Valida el índice contra el registro de rutas sensibles, fallando cerrado.
set -uo pipefail
ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || exit 1
CONFIG="$ROOT/config/sensitive-paths.yaml"
if [[ ! -e "$CONFIG" ]]; then
  echo "RUTAS SENSIBLES: falta $CONFIG; commit bloqueado." >&2
  exit 1
fi
if [[ ! -r "$CONFIG" ]]; then
  echo "RUTAS SENSIBLES: no se puede leer $CONFIG; commit bloqueado." >&2
  exit 1
fi
tmp=$(mktemp -d) || exit 1
trap 'rm -f "$tmp/patterns" "$tmp/staged"; rmdir "$tmp"' EXIT
# Sin PyYAML, con claves duplicadas o con esquema inválido se bloquea.
PARSER="$(dirname "${BASH_SOURCE[0]}")/../.claude/hooks/lib/sensitive-registry.py"
if ! python3 "$PARSER" "$CONFIG" > "$tmp/patterns"; then
  # Diagnóstico: nombrar el nivel protegido que no declara ni rutas ni 'paths: []'.
  for level in N4 N3 N2; do
    sed -n "/^  ${level}:/,/^  [A-Za-z]/p" "$CONFIG" | grep -qE '^[[:space:]]*(-[[:space:]]|paths:[[:space:]]*\[)' \
      || echo "RUTAS SENSIBLES: el nivel ${level} no tiene rutas ni 'paths: []'." >&2
  done
  echo "RUTAS SENSIBLES: commit bloqueado (fail-closed)." >&2
  exit 1
fi
ALLOW=()
PATTERNS=()
while IFS= read -r entry; do
  level=${entry%%$'\t'*}; pat=${entry#*$'\t'}
  if [[ "$level" == ALLOW ]]; then ALLOW+=("$pat"); else PATTERNS+=("$entry"); fi
done < "$tmp/patterns"
if ! git -C "$ROOT" diff --cached --name-only --diff-filter=ACMRT -z > "$tmp/staged"; then
  echo "RUTAS SENSIBLES: no se pudo enumerar el índice (no se pudo leer el índice); commit bloqueado." >&2
  exit 1
fi
bad=0
while IFS= read -r -d '' f; do
  allowed=0
  for a in "${ALLOW[@]}"; do
    [[ "$f" == $a ]] && { allowed=1; break; }
  done
  ((allowed)) && continue
  for entry in "${PATTERNS[@]}"; do
    level=${entry%%$'\t'*}; pat=${entry#*$'\t'}
    if [[ "$f" == $pat ]]; then
      echo "RUTAS SENSIBLES: '$f' está en el índice y coincide con $level ($pat)." >&2
      bad=1
      break
    fi
  done
done < "$tmp/staged"
if ((bad)); then
  echo "Quita la ruta del índice: git rm --cached <ruta>." >&2
  exit 1
fi
exit 0
