#!/usr/bin/env bash
# check-staged-sensitive.sh — ninguna ruta N3+ de config/sensitive-paths.yaml entra en un commit.
# Lo llama .githooks/pre-commit (paso 3). Mira lo que de verdad hay en stage: todo estado salvo el borrado
# (incluido el cambio de tipo fichero <-> enlace); sacar un fichero sensible del repo es lo deseable.
# Mismo criterio de patrones que .claude/hooks/block-sensitive-tracking.sh: glob de `case`,
# la allowlist gana, niveles N4/N3/N2.
# La política se lee de HEAD (o del índice en el primer commit), no del árbol de trabajo. Si el repo no la
# tiene, falla cerrado; el hook solo llama a este guion en repos que la declaran.
# Para ampliar la allowlist con un fixture nuevo hacen falta DOS commits: primero la allowlist, después el
# fixture (la allowlist que cuenta es la de HEAD, no la del commit en curso).
# Uso: check-staged-sensitive.sh [raíz-del-repo]
set -uo pipefail

ROOT="${1:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
# La política sale del commit (HEAD) o, en el primer commit, del índice; NUNCA del árbol de trabajo:
# borrar o editar el fichero sin commitear no la debilita. Sin política en ninguno, falla cerrado.
REL="config/sensitive-paths.yaml"
CONFIG="$(mktemp)"; trap 'rm -f "$CONFIG"' EXIT
if ! git -C "$ROOT" show "HEAD:$REL" > "$CONFIG" 2>/dev/null \
   && ! git -C "$ROOT" show ":$REL" > "$CONFIG" 2>/dev/null; then
  echo "🛑 SENSIBLE: no hay política $REL en HEAD ni en el índice; commit bloqueado (falla cerrado)." >&2
  exit 1
fi

yaml_items() { grep '^[[:space:]]*-[[:space:]]' | sed 's/^[[:space:]]*-[[:space:]]*//; s/[[:space:]]*$//; s/^"//; s/"$//'; }

ALLOW=(); BLOCK=()
while IFS= read -r p; do [ -n "$p" ] && ALLOW+=("$p"); done < <(sed -n '/^allowlist:/,/^$/p' "$CONFIG" | yaml_items)
for level in N4 N3 N2; do
  while IFS= read -r p; do [ -n "$p" ] && BLOCK+=("$p"); done < <(sed -n "/^  ${level}:/,/^  [A-Za-z]/p" "$CONFIG" | yaml_items)
done

# El diff va a un fichero: un fallo de git (índice bloqueado, repo corrupto) no puede pasar por
# «no hay rutas». Si no se puede leer el stage, falla cerrado.
STAGED="$(mktemp)"; trap 'rm -f "$CONFIG" "$STAGED"' EXIT
if ! git -C "$ROOT" diff --cached --name-only --diff-filter=d -z > "$STAGED" 2>/dev/null; then
  echo "🛑 SENSIBLE: no se pudo leer el stage (git diff --cached falló); bloqueado (falla cerrado)." >&2
  exit 1
fi

hits=()
while IFS= read -r -d '' f; do
  ok=0
  for p in "${ALLOW[@]+"${ALLOW[@]}"}"; do
    # shellcheck disable=SC2254
    case "$f" in $p) ok=1; break ;; esac
  done
  [ "$ok" -eq 1 ] && continue
  for p in "${BLOCK[@]+"${BLOCK[@]}"}"; do
    # shellcheck disable=SC2254
    case "$f" in $p) hits+=("$f"); break ;; esac
  done
done < "$STAGED"

if [ "${#hits[@]}" -gt 0 ]; then
  echo "🛑 SENSIBLE: commit bloqueado; rutas N3+ en stage (config/sensitive-paths.yaml):" >&2
  printf '   %s\n' "${hits[@]}" >&2
  echo "   Quítalas del stage: git restore --staged <ruta>. Si es un fixture de prueba, añádelo a la allowlist en un commit previo y luego el fixture." >&2
  exit 1
fi
exit 0
