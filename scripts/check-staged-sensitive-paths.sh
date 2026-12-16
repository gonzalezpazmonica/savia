#!/usr/bin/env bash
# check-staged-sensitive-paths.sh — SE-258 S1 / auditoría externa 3 (hallazgo 1).
# Valida los nombres del índice de git contra el registro N2-N4 de config/sensitive-paths.yaml.
# Lo invoca .githooks/pre-commit: decide git sobre lo que de verdad va en stage, sin depender de cómo
# se invocó `git add` (git -C, scripts, heredocs). Sale 1 y nombra las rutas si alguna está registrada
# y no está en la allowlist. Sin registro no hay nada que aplicar; registro ilegible falla cerrado.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || {
  echo "🛑 RUTAS SENSIBLES: no se pudo localizar el repositorio; commit bloqueado." >&2
  exit 1
}
CONFIG="$ROOT/config/sensitive-paths.yaml"
[[ -e "$CONFIG" ]] || exit 0
if [[ ! -r "$CONFIG" ]]; then
  echo "🛑 RUTAS SENSIBLES: no se puede leer $CONFIG; commit bloqueado (fail-closed)." >&2
  exit 1
fi

_fail() {
  echo "🛑 RUTAS SENSIBLES: registro $CONFIG inválido ($1); commit bloqueado (fail-closed)." >&2
  exit 1
}

# _section <expresión sed de rango>: líneas de la sección. Falla si sed falla.
_section() { sed -n "$1" "$CONFIG"; }
# _items: elementos de lista "- valor" de stdin, sin comillas. Sin elementos no es error aquí.
_items() {
  { grep '^[[:space:]]*-[[:space:]]' || [[ $? -eq 1 ]]; } \
    | sed 's/^[[:space:]]*-[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//'
}

# Estructura mínima obligatoria: sin ella un parseo vacío dejaría pasar todo.
grep -q '^levels:' "$CONFIG" || _fail "falta 'levels:'"
grep -q '^allowlist:' "$CONFIG" || _fail "falta 'allowlist:'"
for level in N4 N3 N2; do
  grep -q "^  ${level}:" "$CONFIG" || _fail "falta el nivel ${level}"
done

ALLOW=()
PATTERNS=()
sec="$(_section '/^allowlist:/,/^$/p')" || _fail "no se pudo leer allowlist"
mapfile -t ALLOW < <(_items <<<"$sec")
for level in N4 N3 N2; do
  sec="$(_section "/^  ${level}:/,/^  [A-Za-z]/p")" || _fail "no se pudo leer ${level}"
  n=0
  while IFS= read -r p; do
    [[ -n "$p" ]] && { PATTERNS+=("$level	$p"); n=$((n+1)); }
  done < <(_items <<<"$sec")
  if ((n == 0)); then
    # Solo se admite vacío si está declarado explícitamente (paths: []).
    grep -q '^[[:space:]]*paths:[[:space:]]*\[\][[:space:]]*$' <<<"$sec" \
      || _fail "el nivel ${level} no tiene rutas ni 'paths: []'"
  fi
done
((${#PATTERNS[@]} > 0)) || _fail "sin patrones cargados"

# Enumerar el índice ANTES del bucle y comprobar el resultado: un fallo de git no puede
# parecer «índice vacío» (la sustitución de procesos oculta el código de salida).
STAGED_FILE="$(mktemp)" || _fail "no se pudo crear fichero temporal"
trap 'rm -f "$STAGED_FILE"' EXIT
git -C "$ROOT" diff --cached --name-only --diff-filter=ACMRT -z >"$STAGED_FILE" \
  || _fail "git diff --cached falló; no se pudo enumerar el índice"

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
done <"$STAGED_FILE"

if ((bad)); then
  echo "   Quita la ruta del índice: git rm --cached <ruta>. Si es un fixture de test, añádelo a la allowlist del registro." >&2
  exit 1
fi
exit 0
