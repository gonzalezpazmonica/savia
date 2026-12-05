#!/usr/bin/env bash
# scripts/path-contain-lint.sh — L13: lint de `rm -rf "$VAR…"` sin contención.
#
# Recorre scripts/ y lista cada par (fichero, VAR) de un `rm -rf "$VAR…"` cuya
# variable no ha pasado antes, en el mismo fichero, por `require_contained … "$VAR"`
# (scripts/lib/path-contain.sh). Compara con la lista base congelada
# scripts/path-contain.baseline (líneas `fichero<TAB>VAR`):
#   - un par nuevo, fuera de la lista base        → FALLO (exit 1)
#   - una entrada de la lista base que ya no casa → AVISO (exit 0)
# La lista base solo debe encoger: no se añaden entradas para que pase. Con
# --base-ref REF (p. ej. origin/main) se exige: una entrada que no estuviera ya
# en la lista base de REF → FALLO; una REF ilegible → FALLO (falla cerrado). Una REF
# válida sin lista base (arranque) se acepta con aviso. Consumidor: la fila «contención
# de rm -rf» de validate-ci-local.sh (--fresh-only en CI) pasa --base-ref origin/main.
#
# Uso: path-contain-lint.sh [--root DIR] [--print-current] [--base-ref REF]
set -uo pipefail
# sort y comm deben ordenar igual: en es_ES/en_US discrepan con el tabulador y
# comm compara mal. Orden de bytes siempre.
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRINT=0
BASE_REF=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="$2"; shift 2 ;;
    --print-current) PRINT=1; shift ;;
    --base-ref) BASE_REF="${2:?--base-ref necesita una referencia}"; shift 2 ;;
    *) echo "uso: $0 [--root DIR] [--print-current] [--base-ref REF]" >&2; exit 2 ;;
  esac
done

BASELINE="${ROOT}/scripts/path-contain.baseline"

current="$(python3 - "$ROOT" <<'PY'
import os, re, sys
root = sys.argv[1]
rm_re = re.compile(r'\brm\s+-(?:rf|fr|Rf|fR)\b(?:\s+--)?\s+"\$\{?([A-Za-z_][A-Za-z0-9_]*)')
# require_contained solo cuenta como orden: al inicio de línea o tras ; & | ( ! then do else
call_re = re.compile(r'(?:^|[;&|(]|\bthen|\bdo|\belse|!)\s*require_contained\b(.*)')
# `|| true` / `|| :` justo después de la comprobación: el fallo se descarta.
ignored_re = re.compile(r'\s*\|\|\s*(?:true|:)\b')
def strip_comment(s):
    q = None
    for i, c in enumerate(s):
        if q:
            if c == q:
                q = None
        elif c in "'\"":
            q = c
        elif c == "#" and (i == 0 or s[i-1].isspace()):
            return s[:i]
    return s
pairs = set()
base =os.path.join(root, "scripts")
for dp, dns, fns in os.walk(base):
    dns[:] = sorted(d for d in dns if d not in ("node_modules", ".git", "__pycache__"))
    for fn in sorted(fns):
        full = os.path.join(dp, fn)
        rel = os.path.relpath(full, root)
        if rel == "scripts/path-contain.baseline" or os.path.islink(full):
            continue
        try:
            with open(full, encoding="utf-8") as fh:
                lines = fh.read().splitlines()
        except (UnicodeDecodeError, OSError):
            continue
        contained = set()
        for raw in lines:
            line = strip_comment(raw)
            # Primero lo que esta línea deja contenido; un rm en la misma línea
            # después de la comprobación (`require_contained … && rm -rf …`) cuenta.
            # Solo cuenta una invocación real (inicio de orden, no comentario,
            # cadena ni argumento de echo) cuyo fallo no se ignora.
            for m in call_re.finditer(line):
                args = re.split(r'&&|\|\||;|\||\brm\b', m.group(1))[0]
                if ignored_re.match(m.group(1)[len(args):]):
                    continue
                for v in re.findall(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)', args):
                    contained.add(v)
            for v in rm_re.findall(line):
                if v not in contained:
                    pairs.add((rel, v))
for rel, v in sorted(pairs):
    print(f"{rel}\t{v}")
PY
)" || { echo "path-contain-lint: fallo al recorrer ${ROOT}/scripts" >&2; exit 1; }

if [[ "$PRINT" -eq 1 ]]; then
  [[ -n "$current" ]] && printf '%s\n' "$current"
  exit 0
fi

if [[ ! -f "$BASELINE" ]]; then
  echo "path-contain-lint: falta la lista base ${BASELINE} (falla cerrado)" >&2
  exit 1
fi

base_pairs="$(grep -vE '^[[:space:]]*(#|$)' "$BASELINE" | sort -u)"
cur_pairs="$(printf '%s\n' "$current" | grep -v '^$' | sort -u)"

new="$(comm -23 <(printf '%s\n' "$cur_pairs" | grep -v '^$') <(printf '%s\n' "$base_pairs" | grep -v '^$'))"
stale="$(comm -13 <(printf '%s\n' "$cur_pairs" | grep -v '^$') <(printf '%s\n' "$base_pairs" | grep -v '^$'))"

if [[ -n "$BASE_REF" ]]; then
  if ! git -C "$ROOT" rev-parse --verify --quiet "${BASE_REF}^{commit}" >/dev/null 2>&1; then
    echo "path-contain-lint: referencia ilegible ${BASE_REF} (falla cerrado)" >&2
    exit 1
  fi
  if ! git -C "$ROOT" cat-file -e "${BASE_REF}:scripts/path-contain.baseline" 2>/dev/null; then
    # Arranque: la referencia es válida pero aún no tiene lista base (la PR que la
    # introduce). Único caso aceptado sin comparar; con una referencia ilegible o un
    # fallo de lectura se sigue fallando cerrado.
    echo "AVISO: scripts/path-contain.baseline no existe en ${BASE_REF}; no hay con qué comparar (arranque de la lista)"
  else
    ref_list="$(git -C "$ROOT" show "${BASE_REF}:scripts/path-contain.baseline" 2>/dev/null)" || {
      echo "path-contain-lint: no se pudo leer scripts/path-contain.baseline en ${BASE_REF} (falla cerrado)" >&2
      exit 1
    }
    ref_pairs="$(printf '%s\n' "$ref_list" | grep -vE '^[[:space:]]*(#|$)' | sort -u)"
    grown="$(comm -23 <(printf '%s\n' "$base_pairs" | grep -v '^$') <(printf '%s\n' "$ref_pairs" | grep -v '^$'))"
    if [[ -n "$grown" ]]; then
      while IFS= read -r l; do
        echo "FALLO: la lista base crece respecto a ${BASE_REF} (solo puede encoger): ${l}"
      done <<<"$grown"
      exit 1
    fi
  fi
fi

if [[ -n "$stale" ]]; then
  while IFS= read -r l; do
    echo "AVISO: entrada de la lista base que ya no casa (quítala): ${l}"
  done <<<"$stale"
fi

if [[ -n "$new" ]]; then
  while IFS= read -r l; do
    echo "FALLO: rm -rf sin require_contained (scripts/lib/path-contain.sh): ${l}"
  done <<<"$new"
  exit 1
fi
exit 0
