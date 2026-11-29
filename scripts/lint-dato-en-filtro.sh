#!/usr/bin/env bash
# lint-dato-en-filtro.sh — un dato nunca forma parte del texto de un programa (segunda mitad).
#
# Clases (lecciones de seguridad de la semana):
#   L4-sed    sed "s/…/$dato/"            → validar contra expresión cerrada o editar con Python por argv
#   L4-awk    awk "…$dato…"               → awk -v nombre="$dato" '…'
#   L4-jq     jq [-opts] "…$dato…"        → jq --arg / --argjson
#   L5-printf printf '{…%s…}' / "{…$x…}"  → jq -n --arg … o json.dumps por argv
#   L5-echo   echo "{…$x…}"               → ídem
# La primera mitad (python3 -c, bash -c, eval, source) es scripts/lint-dato-en-programa.sh.
#
# Recorre scripts/, .claude/hooks/ y projects/*/scripts (solo shell: *.sh, *.bash o sin
# extensión con shebang de shell). Las líneas de comentario no cuentan.
# Salida: una línea por hallazgo nuevo `fichero:línea:clase:texto`, avisos de entradas de la
# lista base que ya no casan y, al final, el conteo de ficheros analizados (L8).
# Códigos: 0 sin hallazgos nuevos · 1 con nuevos · 2 si no pudo leer algo o no analizó nada.
#
# Lista base: líneas `clase<TAB>fichero<TAB>texto normalizado` (espacios colapsados). Cada
# aparición cuenta: una copia idéntica de una línea congelada en el mismo fichero es nueva.
#
# Uso: lint-dato-en-filtro.sh [--root DIR] [--baseline FICHERO] [--write-baseline]
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BASELINE=""
WRITE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:?--root necesita un directorio}"; shift 2 ;;
    --baseline) BASELINE="${2:?--baseline necesita un fichero}"; shift 2 ;;
    --write-baseline) WRITE=1; shift ;;
    -h|--help) sed -n '2,21p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "lint-dato-en-filtro: opción desconocida: $1" >&2; exit 2 ;;
  esac
done
[[ -n "$BASELINE" ]] || BASELINE="$ROOT/scripts/lint-dato-en-filtro.baseline"

if [[ ! -d "$ROOT" ]]; then echo "ERROR: no existe la raíz: $ROOT" >&2; exit 2; fi
if [[ $WRITE -eq 0 && ! -r "$BASELINE" ]]; then
  echo "ERROR: no puedo leer la lista base: $BASELINE" >&2; exit 2
fi

errors=0
files=()
dirs=()
for d in "$ROOT/scripts" "$ROOT/.claude/hooks" "$ROOT"/projects/*/scripts; do
  [[ -d "$d" ]] && dirs+=("$d")
done

is_shell() { # is_shell <ruta absoluta>
  local base="${1##*/}" first=""
  case "$base" in
    *.sh|*.bash) return 0 ;;
    *.*) return 1 ;;
  esac
  IFS= read -r first < "$1" || true
  [[ "$first" =~ ^#!.*(/|env[[:space:]]+)(ba|da|k|z)?sh([[:space:]]|$) ]]
}

if [[ ${#dirs[@]} -gt 0 ]]; then
  find_err="$(mktemp)"
  while IFS= read -r -d '' f; do
    if [[ ! -r "$f" ]]; then
      echo "ERROR: no puedo leer ${f#"$ROOT"/}" >&2
      errors=$((errors + 1)); continue
    fi
    is_shell "$f" && files+=("$f")
  done < <(find "${dirs[@]}" \( -name node_modules -o -name .git -o -name target -o -name dist \) -prune \
             -o -type f -print0 2>"$find_err")
  if [[ -s "$find_err" ]]; then
    sed 's/^/ERROR: /' "$find_err" >&2
    errors=$((errors + 1))
  fi
  cat /dev/null > "$find_err"; unlink "$find_err"
fi

findings="$(mktemp)"
trap 'unlink "$findings" 2>/dev/null' EXIT

# Detector. Un dato se expande con $nombre, ${…}, $(…), $1, $@, $*, $#, $?, $!, $$; un `\$`
# escapado o un `$` seguido de / o de fin de cadena (ancla de regex) no es interpolación.
# Dentro de comillas dobles el cuerpo se recorre como ([^"\\]|\\.)* para no cortar en \".
if [[ ${#files[@]} -gt 0 ]]; then
  for f in "${files[@]}"; do
    awk -v rel="${f#"$ROOT"/}" '
      function norm(s) { gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
      function hit(cls) { print rel "\t" FNR "\t" cls "\t" norm($0) }
      /^[ \t]*#/ { next }
      /(^|[^A-Za-z0-9_-])sed[^|]*"s[|#\/]([^"\\]|\\.)*\$[{(A-Za-z0-9_@*#?!$]/ { hit("L4-sed") }
      /(^|[^A-Za-z0-9_-])awk +"([^"\\]|\\.)*\$[{(A-Za-z0-9_@*#?!$]/ { hit("L4-awk") }
      /(^|[^A-Za-z0-9_-])jq( +-[-A-Za-z]+)* +"([^"\\]|\\.)*\$[{(A-Za-z0-9_@*#?!$]/ { hit("L4-jq") }
      /(^|[^A-Za-z0-9_-])printf +(-- +)?('\''\{[^'\'']*%s|'\''\{[^'\'']*'\''"?\$[{(A-Za-z0-9_@*#?!$]|"\{([^"\\]|\\.)*(%s|\$[{(A-Za-z0-9_@*#?!$]))/ { hit("L5-printf") }
      /(^|[^A-Za-z0-9_-])echo +(-[neE]+ +)?('\''\{[^'\'']*'\''"?\$[{(A-Za-z0-9_@*#?!$]|"\{([^"\\]|\\.)*\$[{(A-Za-z0-9_@*#?!$])/ { hit("L5-echo") }
    ' "$f" >> "$findings" || { echo "ERROR: falló el análisis de ${f#"$ROOT"/}" >&2; errors=$((errors + 1)); }
  done
fi

nfiles=${#files[@]}

if [[ $WRITE -eq 1 ]]; then
  if [[ $errors -gt 0 || $nfiles -eq 0 ]]; then
    echo "ERROR: no escribo la lista base: errores=$errors, ficheros analizados=$nfiles" >&2; exit 2
  fi
  {
    echo "# Lista base congelada de scripts/lint-dato-en-filtro.sh (clases L4 y L5)."
    echo "# Formato: clase<TAB>fichero<TAB>texto normalizado. No añadir entradas a mano:"
    echo "# los casos nuevos se arreglan con awk -v, jq --arg/--argjson, jq -n --arg o json.dumps."
    awk -F'\t' '{ print $3 "\t" $1 "\t" $4 }' "$findings" | LC_ALL=C sort
  } > "$BASELINE"
  echo "lista base escrita: $(grep -vc '^#' "$BASELINE") entradas · ficheros analizados: $nfiles"
  exit 0
fi

summary="$(LINT_BFILE="$BASELINE" awk -F'\t' '
  FILENAME == ENVIRON["LINT_BFILE"] { if ($0 ~ /^#/ || $0 == "") next; k = $1 "\t" $2 "\t" $3; base[k]++; bcls[$1]++; nb++; next }
  {
    k = $3 "\t" $1 "\t" $4
    if (base[k] > 0) { base[k]--; old++ }
    else { print $1 ":" $2 ":" $3 ":" $4; new++ }
  }
  END {
    for (k in base) if (base[k] > 0) {
      split(k, p, "\t")
      for (i = 0; i < base[k]; i++) print "AVISO: entrada de la lista base que ya no casa: " p[2] ": " p[1] ": " p[3] > "/dev/stderr"
      stale += base[k]
    }
    s = ""; for (c in bcls) s = s " " c "=" bcls[c]
    printf "#SUMMARY\t%d\t%d\t%d\t%d\t%s\n", new + 0, old + 0, stale + 0, nb + 0, s
  }' "$BASELINE" "$findings")"

printf '%s\n' "$summary" | grep -v '^#SUMMARY'
IFS=$'\t' read -r _ n_new n_old n_stale n_base by_cls < <(printf '%s\n' "$summary" | grep '^#SUMMARY')
echo "lint-dato-en-filtro: ficheros analizados: $nfiles · nuevos: $n_new · congelados: $n_old · obsoletos: $n_stale · lista base: $n_base (${by_cls# })"

if [[ $errors -gt 0 || $nfiles -eq 0 ]]; then
  [[ $nfiles -eq 0 ]] && echo "ERROR: no se analizó ningún fichero" >&2
  exit 2
fi
[[ "$n_new" -eq 0 ]] || exit 1
exit 0
