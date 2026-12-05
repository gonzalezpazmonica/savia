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
heredoc_re = re.compile(r'(?<!<)<<(-?)\s*(["\']?)([A-Za-z_][A-Za-z0-9_]*)\2')
cut_re = re.compile(r'\b(?:exit|return|die|abort)\b')
def mask(s):
    # Quita el comentario y vacía el contenido de las comillas (mismas posiciones):
    # lo que queda es solo la estructura de la orden.
    out, q, i, keep = [], None, 0, False
    while i < len(s):
        c = s[i]
        if q:
            if c == "\\" and q == '"' and i + 1 < len(s):
                out.append("  "); i += 2; continue
            # El delimitador de un heredoc entre comillas (<<'EOF') se conserva.
            out.append(c if (c == q or keep) else " ")
            if c == q:
                q = None; keep = False
        elif c in "'\"":
            q = c; out.append(c)
            keep = re.search(r'<<-?\s*$', "".join(out[:-1])) is not None
        elif c == "#" and (i == 0 or s[i-1].isspace()):
            break
        else:
            out.append(c)
        i += 1
    return "".join(out)
def logical_lines(raw_lines):
    # Une las continuaciones (barra final, o && || | al final) y marca los heredocs.
    res, i, here = [], 0, None
    while i < len(raw_lines):
        cur = raw_lines[i]; i += 1
        if here:
            res.append((cur, True))
            if (cur.lstrip("\t") if here[0] else cur).strip() == here[1]:
                here = None
            continue
        while i < len(raw_lines):
            m = mask(cur).rstrip()
            if m.endswith("\\"):
                cur = cur.rstrip()[:-1].rstrip() + " " + raw_lines[i]
            elif m.endswith(("&&", "||", "|")):
                cur = cur + " " + raw_lines[i]
            else:
                break
            i += 1
        hm = heredoc_re.search(mask(cur))
        if hm:
            here = (bool(hm.group(1)), hm.group(3))
        res.append((cur, False))
    return res
def cuts_flow(tail, ahead):
    """¿El fallo de la comprobación corta el flujo hacia el rm?"""
    t = tail.lstrip()
    if t.startswith("||"):
        r = t[2:].lstrip()
        if re.match(r'(?:exit|return|die|abort)\b', r):
            return True
        if r.startswith("{"):
            blk = re.sub(r'\$\{[^}]*\}', '', r + " " + ahead).split("}")[0]
            return bool(cut_re.search(blk))
        return False
    if t.startswith("&&"):
        r = t[2:]
        return bool(re.search(r'\brm\b', r)) or cuts_flow(r[r.find("||"):] if "||" in r else "", ahead)
    return False
def count_calls(M, L, ahead):
    """(posición, variables) de las comprobaciones cuyo fallo corta el flujo."""
    found = []
    for m in re.finditer(r'\brequire_contained\b', M):
        s, e = m.start(), m.end()
        seg = re.split(r';|(?<!&)&(?!&)', M[:s])[-1]
        # Solo `{` es agrupador: `exit` dentro de `( … )` sale del subshell y el rm sigue.
        seg = re.sub(r'^\s*(?:(?:then|do|else)\b|\{)\s*', '', seg)
        pre = seg.rstrip()
        if "||" in seg or re.search(r'(?<!\|)\|(?!\|)', seg):
            continue
        k = re.search(r'&&|\|\||;|\||&|\brm\b', M[e:])
        k = k.start() if k else len(M) - e
        tail = M[e + k:]
        if re.search(r'(?:^|\s)(?:if|elif|while|until)\s+!$', pre):
            # La ventana de corte empieza en then/do y acaba en fi/done.
            comb = tail + " " + ahead
            th = re.search(r'\b(?:then|do)\b', comb)
            win = re.split(r'\b(?:fi|done)\b', comb[th.end():])[0] if th else ""
            ok = bool(cut_re.search(win) or re.search(r'\b(?:continue|break)\b', win))
        elif pre == "" or pre.endswith("&&"):
            ok = cuts_flow(tail, ahead)
        else:
            ok = False
        if ok:
            found.append((s, re.findall(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)', L[e:e + k])))
    return found
pairs = set()
base = os.path.join(root, "scripts")
for dp, dns, fns in os.walk(base):
    dns[:] = sorted(d for d in dns if d not in ("node_modules", ".git", "__pycache__"))
    for fn in sorted(fns):
        full = os.path.join(dp, fn)
        rel = os.path.relpath(full, root)
        if rel == "scripts/path-contain.baseline" or os.path.islink(full):
            continue
        try:
            with open(full, encoding="utf-8") as fh:
                lines = logical_lines(fh.read().splitlines())
        except (UnicodeDecodeError, OSError):
            continue
        contained = set()
        for idx, (raw, in_here) in enumerate(lines):
            M = mask(raw)
            line = raw[:len(M)]
            calls = []
            if not in_here:
                # Solo cuenta una invocación real (inicio de orden; no comentario,
                # cadena, heredoc ni argumento de echo) cuyo fallo corta el flujo
                # hacia el rm. Un rm en la misma línea tras la comprobación cuenta.
                ahead = " ".join(mask(x[0]) for x in lines[idx + 1:idx + 7])
                calls = count_calls(M, line, ahead)
            for rm in rm_re.finditer(line):
                v = rm.group(1)
                if v not in contained and not any(pos < rm.start() and v in vs for pos, vs in calls):
                    pairs.add((rel, v))
            for pos, vs in calls:
                contained.update(vs)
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
