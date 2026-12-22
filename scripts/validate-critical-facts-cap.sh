#!/usr/bin/env bash
# scripts/validate-critical-facts-cap.sh
# SPEC-185: Validates docs/critical-facts.md is <= 150 tokens between markers.
# Exit 1 if cap exceeded; exit 0 if under cap.
# Token approximation: words * 1.3 (good for Spanish/English mixed text).
#
# --clean-clone [--root DIR] — SE-487 R3: los ficheros versionados que se cargan
# al arrancar no llevan datos de ninguna persona. Revisa CLAUDE.md, sus @imports
# versionados (también anidados, hasta 5 niveles), AGENTS.md, .opencode/CLAUDE.md,
# docs/critical-facts.md y la instantánea docs/llms-full.txt. Falla si alguno contiene:
#   - un slug de .claude/profiles/users/* distinto de «template» (perfiles locales);
#   - el nombre (identity.md → name:) de esos perfiles locales;
#   - una ruta personal: /home/<x>, /Users/<x> (también /mnt/c/Users/<x>) o C:\Users\<x>, C:/Users/<x>;
#   - restos del generador antiguo de critical-facts («profile slug `x`», «activated AAAA-»).
# Las dos últimas reglas no dependen de datos locales: funcionan igual en la CI.
# Fuera de un repo git se revisan todos los @imports existentes.
# Salida: 0 limpio · 1 hallazgos · 2 error (fichero obligatorio ausente, uso).

set -uo pipefail
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh" || exit 2

# Fail-closed: sin una herramienta no se puede garantizar el control, y una ausencia no puede
# leerse como «sin hallazgos» (antes, sin sed o grep, el clean-clone daba PASS).
for _tool in awk sed grep wc cut sort head; do
  command -v "$_tool" >/dev/null 2>&1 || { echo "ERROR: herramienta requerida ausente: $_tool" >&2; exit 2; }
done

# @imports como los reconoce scripts/context-fixed-measure.sh (imports_of): fuera de bloques de
# código y de código en línea, también en mitad de línea, y solo si llevan «/» o extensión.
# Un fallo de awk devuelve distinto de cero: no se confunde con «sin imports».
_imports_of() {
  awk '
    /^[[:space:]]*```/ { fence = !fence; next }
    fence { next }
    {
      line = $0
      gsub(/`[^`]*`/, "", line)
      while (match(line, /(^|[[:space:]])@([A-Za-z0-9_.\/~-]|[^[:print:][:cntrl:]]|[[:alpha:]])+/)) {
        tok = substr(line, RSTART, RLENGTH); line = substr(line, RSTART + RLENGTH)
        sub(/^[[:space:]]*@/, "", tok); sub(/[.,;:]+$/, "", tok)
        if (tok ~ /\// || tok ~ /\.[A-Za-z0-9_][A-Za-z0-9_]?[A-Za-z0-9_]?[A-Za-z0-9_]?[A-Za-z0-9_]?$/) print tok
      }
    }
  ' "$1"
}

# ── SE-487: modo --clean-clone ───────────────────────────────────────────────
_cc_report() { echo "FAIL $1: $2"; FOUND=$((FOUND+1)); }
clean_clone_guard() {
  local ROOT f imp d slug name t hit rc is_git=false FOUND=0
  local -a REQUIRED OPTIONAL FILES TERMS
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --root) ROOT="${2:-}"; shift ;;
      *) echo "ERROR: argumento desconocido: $1" >&2; return 2 ;;
    esac
    shift
  done
  [[ -d "$ROOT" ]] || { echo "ERROR: --root no es un directorio: $ROOT" >&2; return 2; }
  cd "$ROOT" || return 2

  # ── Ficheros de arranque ─────────────────────────────────────────────────────
  REQUIRED=(CLAUDE.md docs/critical-facts.md)
  # docs/llms-full.txt no se carga al arrancar, pero es la instantánea pública de estos ficheros.
  OPTIONAL=(AGENTS.md .opencode/CLAUDE.md docs/llms-full.txt)
  for f in "${REQUIRED[@]}"; do
    [[ -f "$f" ]] || { echo "ERROR: falta el fichero de arranque $f" >&2; return 2; }
  done

  git rev-parse --is-inside-work-tree >/dev/null 2>&1 && is_git=true

  FILES=("${REQUIRED[@]}")
  for f in "${OPTIONAL[@]}"; do [[ -f "$f" ]] && FILES+=("$f"); done
  # @imports de CLAUDE.md y, como Claude Code, los anidados (hasta 5 niveles). Los
  # gitignored (perfil activo, memoria local) son locales por diseño.
  local -a level next visited
  local depth impl
  level=(CLAUDE.md docs/critical-facts.md)
  visited=("${level[@]}")
  for depth in 1 2 3 4 5; do
    next=()
    for f in "${level[@]}"; do
      impl=$(_imports_of "$f") || { echo "ERROR: no se pudieron extraer los @imports de $f" >&2; return 2; }
      while IFS= read -r imp; do
        [[ -n "$imp" ]] || continue
        # Como Claude Code: relativo al fichero que importa; si no existe, relativo a la
        # raíz (revisar de más antes que de menos). Se normaliza respecto a la raíz.
        [[ "$imp" == /* || "$imp" == "~"* ]] && continue
        local rel
        rel="$(cd "$(dirname "$f")" 2>/dev/null && cd "$(dirname "$imp")" 2>/dev/null && pwd)/$(basename "$imp")"
        rel="${rel#"$PWD"/}"
        [[ -f "$rel" ]] && imp="$rel"
        [[ -f "$imp" ]] || continue
        if $is_git && git check-ignore -q "$imp" 2>/dev/null; then continue; fi
        # «Examinado» (FILES) y «recorrido» (visited) son cosas distintas: un fichero ya examinado
        # (critical-facts.md) también debe recorrerse para llegar a sus imports anidados.
        [[ " ${FILES[*]} " == *" $imp "* ]] || FILES+=("$imp")
        [[ " ${visited[*]} " == *" $imp "* ]] && continue
        visited+=("$imp"); next+=("$imp")
      done <<< "$impl"
    done
    [[ ${#next[@]} -eq 0 ]] && break
    level=("${next[@]}")
  done

  # ── Datos de perfiles locales ────────────────────────────────────────────────
  # Términos de menos de 3 caracteres darían falsos positivos con -w: se omiten.
  TERMS=()
  local profiles=0
  if [[ -d .claude/profiles/users ]]; then
    for d in .claude/profiles/users/*/; do
      [[ -d "$d" ]] || continue
      slug="$(basename "$d")"
      [[ "$slug" == "template" ]] && continue
      profiles=$((profiles+1))
      [[ ${#slug} -ge 3 ]] && TERMS+=("$slug")
      name="$(awk '/^name:/{sub(/^name:[[:space:]]*/,""); sub(/[[:space:]]+#.*$/,""); gsub(/["\047\r]/,""); sub(/[[:space:]]+$/,""); print; exit}' "$d/identity.md" 2>/dev/null)"
      [[ ${#name} -ge 3 ]] && TERMS+=("$name")
    done
  fi

  for f in "${FILES[@]}"; do
    for t in ${TERMS[@]+"${TERMS[@]}"}; do
      grep -qiwF -- "$t" "$f"; rc=$?
      if [[ $rc -eq 0 ]]; then
        _cc_report "$f" "contiene un dato de un perfil local (slug o nombre de .claude/profiles/users/)"
      elif [[ $rc -ne 1 ]]; then
        echo "ERROR: grep falló (rc=$rc) al revisar $f" >&2; return 2
      fi
    done
    local paths
    paths=$(grep -noE '/(home|Users)/[A-Za-z0-9._-]+([^A-Za-z0-9._<-]|$)|[A-Za-z]:[\\/]+Users[\\/]+[A-Za-z0-9._-]' "$f" 2>/dev/null); rc=$?
    if [[ $rc -gt 1 ]]; then echo "ERROR: grep falló (rc=$rc) al revisar $f" >&2; return 2; fi
    while IFS= read -r hit; do
      [[ -n "$hit" ]] || continue
      _cc_report "$f" "ruta personal ${hit}"
    done < <([[ -n "$paths" ]] && printf '%s\n' "$paths" | cut -d: -f1 | sort -u | sed 's/^/en la línea /')
    grep -qE 'profile slug `|activated [0-9]{4}-[0-9]{2}-[0-9]{2}' "$f"; rc=$?
    if [[ $rc -eq 0 ]]; then
      _cc_report "$f" "identidad de una persona activa (formato del generador antiguo de critical-facts)"
    elif [[ $rc -ne 1 ]]; then
      echo "ERROR: grep falló (rc=$rc) al revisar $f" >&2; return 2
    fi
  done

  if [[ "$FOUND" -gt 0 ]]; then
    echo "clean-clone: $FOUND hallazgo(s). Los datos de la persona van en ficheros locales gitignored (CLAUDE.local.md, perfil activo)." >&2
    return 1
  fi
  if [[ "$profiles" -eq 0 ]]; then
    echo "PASS clean-clone: ${#FILES[@]} ficheros de arranque sin rutas personales ni identidad del generador antiguo (0 perfiles locales: reglas de slug y nombre no evaluadas)"
  else
    echo "PASS clean-clone: ${#FILES[@]} ficheros de arranque sin datos personales ($profiles perfiles locales evaluados)"
  fi
  return 0
}

if [[ "${1:-}" == "--clean-clone" ]]; then
  shift
  clean_clone_guard "$@"
  exit $?
fi

FILE="${1:-docs/critical-facts.md}"
CAP="${CRITICAL_FACTS_TOKEN_CAP:-150}"

if [[ ! "$CAP" =~ ^[0-9]+$ ]]; then
  # Antes un tope no numérico («150x») hacía fallar la comparación y daba OK.
  echo "ERROR: CRITICAL_FACTS_TOKEN_CAP must be a non-negative integer: '$CAP'" >&2
  exit 1
fi
# «08» es un error aritmético en octal (y antes acababa en éxito): se fuerza decimal.
CAP=$((10#$CAP))

if [[ ! -f "$FILE" ]]; then
  echo "ERROR: $FILE not found" >&2
  exit 1
fi

# Marcadores: exactamente uno de cada, cada uno en su propia línea, START antes de END.
# Un marcador citado en prosa, dos en la misma línea o END antes de START extraían cero
# palabras (o las equivocadas) y pasaban el tope.
S='<!-- CRITICAL_FACTS_START -->'; E='<!-- CRITICAL_FACTS_END -->'
n_start=$(grep -oF -- "$S" "$FILE" | wc -l); n_end=$(grep -oF -- "$E" "$FILE" | wc -l)
l_start=$(grep -nxF -- "$S" "$FILE" | head -1 | cut -d: -f1)
l_end=$(grep -nxF -- "$E" "$FILE" | head -1 | cut -d: -f1)
n_start=${n_start//[[:space:]]/}; n_end=${n_end//[[:space:]]/}
markers_error() {
  echo "ERROR: markers <!-- CRITICAL_FACTS_START --> / <!-- CRITICAL_FACTS_END --> not found in $FILE (need one of each on their own line, START before END)" >&2
  exit 1
}
[[ "$n_start" == 1 && "$n_end" == 1 && -n "$l_start" && -n "$l_end" ]] || markers_error
require_uint l_start "$l_start" 999999 1
require_uint l_end "$l_end" 999999 1
[[ "$l_start" -lt "$l_end" ]] || markers_error

# Extract content between markers (los marcadores son líneas completas)
CONTENT=$(awk -v s="$S" -v e="$E" '$0 == s {flag=1; next} $0 == e {flag=0} flag' "$FILE") \
  || { echo "ERROR: awk failed extracting $FILE" >&2; exit 2; }

WORDS=$(printf '%s\n' "$CONTENT" | wc -w) || { echo "ERROR: wc failed" >&2; exit 2; }
WORDS=${WORDS//[[:space:]]/}
[[ "$WORDS" =~ ^[0-9]+$ ]] || { echo "ERROR: unreadable word count: '$WORDS'" >&2; exit 2; }
# Approximate token count: words * 1.3 (rounded up via integer math)
TOKENS=$(( (WORDS * 13 + 9) / 10 ))

if [[ "$TOKENS" -gt "$CAP" ]]; then
  echo "FAIL: $FILE has ~$TOKENS tokens ($WORDS words), cap=$CAP" >&2
  echo ""
  echo "Suggested removals (lowest priority first):"
  echo "  - Drop 'Tono' line if Rule 24 already in CLAUDE.md"
  echo "  - Compress 'Gates inmutables' to ID-only refs"
  echo "  - Remove 'Frontend' if not relevant to current task"
  exit 1
fi

echo "OK: $FILE = ~$TOKENS tokens ($WORDS words), cap=$CAP"
exit 0
