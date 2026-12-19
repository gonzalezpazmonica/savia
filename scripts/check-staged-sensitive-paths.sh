#!/usr/bin/env bash
# check-staged-sensitive-paths.sh — SE-258 S1 / auditoría externa 3 (hallazgo 1).
# Valida los nombres del índice de git contra el registro N2-N4 de config/sensitive-paths.yaml.
# Lo invoca .githooks/pre-commit: decide git sobre lo que de verdad va en stage, sin depender de cómo
# se invocó `git add` (git -C, scripts, heredocs). Sale 1 y nombra las rutas si alguna está registrada
# y no está en la allowlist. Registro ausente o ilegible falla cerrado.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "🛑 RUTAS SENSIBLES: no se pudo localizar el repositorio; commit bloqueado." >&2
  exit 1
}
CONFIG="$ROOT/config/sensitive-paths.yaml"
if [[ ! -e "$CONFIG" ]]; then
  echo "🛑 RUTAS SENSIBLES: falta $CONFIG; commit bloqueado (fail-closed)." >&2
  exit 1
fi
if [[ ! -r "$CONFIG" ]]; then
  echo "🛑 RUTAS SENSIBLES: no se puede leer $CONFIG; commit bloqueado (fail-closed)." >&2
  exit 1
fi

_items() {  # _items <expresión sed de rango>
  sed -n "$1" "$CONFIG" | grep '^[[:space:]]*-[[:space:]]' \
    | sed 's/^[[:space:]]*-[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//' || true
}

mapfile -t ALLOW < <(_items '/^allowlist:/,/^$/p')
PATTERNS=()
for level in N4 N3 N2; do
  while IFS= read -r p; do
    [[ -n "$p" ]] && PATTERNS+=("$level	$p")
  done < <(_items "/^  ${level}:/,/^  [A-Za-z]/p")
done

bad=0
while IFS= read -r -d '' f; do
  allowed=0
  for a in "${ALLOW[@]}"; do
    [[ -n "$a" && "$f" == $a ]] && { allowed=1; break; }
  done
  ((allowed)) && continue
  for entry in "${PATTERNS[@]}"; do
    level="${entry%%	*}"; pat="${entry#*	}"
    if [[ "$f" == $pat ]]; then
      echo "🛑 RUTAS SENSIBLES: '$f' está en el índice y coincide con $level ($pat) de config/sensitive-paths.yaml." >&2
      bad=1
      break
    fi
  done
done < <(git -C "$ROOT" diff --cached --name-only --diff-filter=ACMRT -z)

if ((bad)); then
  echo "   Quita la ruta del índice: git rm --cached <ruta>. Si es un fixture de test, añádelo a la allowlist del registro." >&2
  exit 1
fi
exit 0
