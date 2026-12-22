#!/usr/bin/env bash
# check-staged-sensitive.sh — pre-commit: bloquea rutas N3+ declaradas en config/sensitive-paths.yaml (SE-258).
# Uso: check-staged-sensitive.sh [repo]
# - La política se lee de HEAD (no del árbol de trabajo): una copia debilitada sin preparar no la esquiva.
#   Sin HEAD (primera confirmación) se usa el índice.
# - Sin política legible: falla cerrado.
# - Lista ficheros preparados con -z (espacios, saltos de línea y prefijo «-» no rompen el parseo).
# - Borrados no se comprueban: retirar un fichero sensible del repo es lo deseable.
# - La allowlist prevalece sobre los patrones de nivel.
set -uo pipefail

REPO="${1:-.}"
G=(git -C "$REPO")
POLICY_PATH="config/sensitive-paths.yaml"

FROM_HEAD=0
if "${G[@]}" rev-parse -q --verify HEAD >/dev/null 2>&1 \
   && POLICY="$("${G[@]}" show "HEAD:$POLICY_PATH" 2>/dev/null)"; then
  FROM_HEAD=1
elif POLICY="$("${G[@]}" show ":$POLICY_PATH" 2>/dev/null)"; then
  :
else
  echo "SENSIBLE: no hay política $POLICY_PATH en HEAD ni en el índice de $REPO; falla cerrado." >&2
  exit 2
fi

# Patrones de una sección: nivel (N4/N3/N2, bajo levels:) o allowlist (top-level).
# $1 sección, $2 texto de la política (por defecto la activa).
patterns_of() {
  printf '%s\n' "${2-$POLICY}" | awk -v want="$1" '
    /^[^[:space:]#]/ { top = ($0 ~ /^levels:/) ? "levels" : ($0 ~ /^allowlist:/ ? "allowlist" : "other"); sec = ""; next }
    top == "levels" && /^  [A-Za-z0-9_]+:/ { s = $1; sub(/:.*/, "", s); sec = s; next }
    {
      active = (want == "allowlist") ? (top == "allowlist") : (top == "levels" && sec == want)
      if (active && $0 ~ /^[[:space:]]*-[[:space:]]/) {
        sub(/^[[:space:]]*-[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); gsub(/^"|"$/, ""); print
      }
    }'
}

# Política preparada en el mismo commit: se valida contra la de HEAD. Debe tener estructura
# reconocible y no debilitar (quitar patrones de nivel o añadir entradas a la allowlist);
# si es válida y solo amplía, rige la preparada.
if "${G[@]}" rev-parse -q --verify HEAD >/dev/null 2>&1; then
  if ! STAGED="$("${G[@]}" show ":$POLICY_PATH" 2>/dev/null)"; then
    echo "SENSIBLE: la política $POLICY_PATH existe en HEAD y falta en el índice (borrada o renombrada); falla cerrado." >&2
    echo "  Retirar o mover la política lo decide una persona fuera del hook." >&2
    exit 1
  fi
  if [ "$STAGED" != "$POLICY" ]; then
    weak=()
    if ! printf '%s\n' "$STAGED" | grep -q '^levels:'; then
      echo "SENSIBLE: la política $POLICY_PATH preparada no tiene estructura reconocible (levels:/patrones); falla cerrado." >&2
      exit 2
    fi
    for l in N4 N3 N2; do
      while IFS= read -r p; do
        [ -z "$p" ] && continue
        patterns_of "$l" "$STAGED" | grep -Fxq -- "$p" || weak+=("quita [$l] $p")
      done < <(patterns_of "$l" "$POLICY")
    done
    while IFS= read -r p; do
      [ -z "$p" ] && continue
      patterns_of allowlist "$POLICY" | grep -Fxq -- "$p" || weak+=("añade a la allowlist $p")
    done < <(patterns_of allowlist "$STAGED")
    if [ "${#weak[@]}" -gt 0 ]; then
      echo "SENSIBLE: la política $POLICY_PATH preparada debilita la de HEAD; falla cerrado:" >&2
      printf '  %s\n' "${weak[@]}" >&2
      echo "  Un cambio que debilite la política lo decide una persona fuera del hook." >&2
      exit 1
    fi
    POLICY="$STAGED"
  fi
fi

# La política activa (HEAD, índice o primer commit) debe tener estructura y al menos un patrón de nivel;
# si no, no protegería nada y aprobaría todo.
if ! printf '%s\n' "$POLICY" | grep -q '^levels:' \
   || [ -z "$( { patterns_of N4; patterns_of N3; patterns_of N2; } | tr -d '[:space:]')" ]; then
  echo "SENSIBLE: la política $POLICY_PATH no tiene estructura reconocible o no define patrones de nivel; falla cerrado." >&2
  exit 2
fi

mapfile -t ALLOW < <(patterns_of allowlist)
LEVELS=(N4 N3 N2)
mapfile -t PATS_N4 < <(patterns_of N4)
mapfile -t PATS_N3 < <(patterns_of N3)
mapfile -t PATS_N2 < <(patterns_of N2)

# Política sin referencia en HEAD (primer commit o política nueva): nada la compara con una
# base de confianza, así que una allowlist que cubra un patrón de nivel la anularía
# (la allowlist prevalece). Se rechaza si algún ejemplar de un patrón de nivel casa con ella.
if [ "$FROM_HEAD" -eq 0 ]; then
  broad=()
  for a in "${ALLOW[@]}"; do
    [ -z "$a" ] && continue
    for q in "${PATS_N4[@]}" "${PATS_N3[@]}" "${PATS_N2[@]}"; do
      [ -z "$q" ] && continue
      sample="${q//\*/x}"
      # shellcheck disable=SC2254
      case "$sample" in $a) broad+=("$a cubre $q"); break ;; esac
    done
  done
  if [ "${#broad[@]}" -gt 0 ]; then
    echo "SENSIBLE: la política $POLICY_PATH no tiene base en HEAD y su allowlist cubre rutas protegidas; falla cerrado:" >&2
    printf '  %s\n' "${broad[@]}" >&2
    echo "  Acota la allowlist a fixtures concretos; ampliarla lo decide una persona." >&2
    exit 1
  fi
fi

matches() { # $1 fichero, resto patrones
  local f="$1" p; shift
  for p in "$@"; do
    [ -z "$p" ] && continue
    case "$f" in $p) return 0 ;; esac
  done
  return 1
}

# El listado pasa por un fichero para poder mirar el código de salida de git.
STAGED_LIST="$(mktemp)" || { echo "SENSIBLE: no se pudo leer el stage (mktemp falló); falla cerrado." >&2; exit 1; }
trap 'rm -f "$STAGED_LIST"' EXIT
if ! "${G[@]}" diff --cached --name-only -z --diff-filter=ACMRT > "$STAGED_LIST" 2>/dev/null; then
  echo "SENSIBLE: no se pudo leer el stage (git diff --cached falló); falla cerrado." >&2
  exit 1
fi

bad=()
while IFS= read -r -d '' f; do
  matches "$f" "${ALLOW[@]}" && continue
  for l in "${LEVELS[@]}"; do
    declare -n arr="PATS_$l"
    if matches "$f" "${arr[@]}"; then bad+=("[$l] $f"); break; fi
  done
done < "$STAGED_LIST"

if [ "${#bad[@]}" -gt 0 ]; then
  echo "SENSIBLE: commit bloqueado — rutas protegidas en el índice:" >&2
  for b in "${bad[@]}"; do printf '  %s\n' "$b" >&2; done
  echo "  Quítalas del índice (git rm --cached) o, si son fixtures, añádelas a la allowlist de $POLICY_PATH." >&2
  exit 1
fi
exit 0
