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
func_head_re = re.compile(r'(?:^|[;&|(]|\s)(?:function\s+[\w:.-]+(?:\s*\(\s*\))?|[\w:.-]+\s*\(\s*\))\s*$')
brace_re = re.compile(r'(?:(?<=^)|(?<=[\s;&|()]))(\{|\})(?=$|[\s;&|()])')
def scan(M, st, upto, idx):
    """Estado tras leer M[:upto]: (pila de marcos, bucles abiertos, cabecera pendiente).
    Cada marco es (tipo, id, profundidad de paréntesis): tipo `func` (llaves de función),
    `sub` (función con cuerpo `( … )`, donde `exit` solo sale del subshell) o `brace`.
    Cada marco y cada bucle llevan un id único (línea, posición): sirve para dar por
    contenida una variable solo mientras siga abierto el ámbito donde el corte es efectivo."""
    stack, loops, pending = [list(f) for f in st[0]], list(st[1]), st[2]
    txt = re.sub(r'\$\{[^}]*\}', 'V', M[:upto])
    events = [(m.start(), m.group(1)) for m in brace_re.finditer(txt)]
    events += [(m.start(), "do") for m in re.finditer(r'\bdo\b', txt)]
    events += [(m.start(), "done") for m in re.finditer(r'\bdone\b', txt)]
    events += [(m.start(), m.group(0)) for m in re.finditer(r'[()]', txt)]
    for pos, kind in sorted(events):
        uid = (idx, pos)
        if kind == "{":
            isf = bool(pending or func_head_re.search(txt[:pos]))
            stack.append(["func" if isf else "brace", uid, 0])
            pending = False
        elif kind == "}":
            if stack:
                stack.pop()
        elif kind == "do":
            loops.append(uid)
        elif kind == "done":
            if loops:
                loops.pop()
        elif kind == "(":
            subs = [f for f in stack if f[0] == "sub"]
            if pending or func_head_re.search(txt[:pos]):
                stack.append(["sub", uid, 1])
                pending = False
            elif subs:
                subs[-1][2] += 1
        elif kind == ")":
            subs = [f for f in stack if f[0] == "sub"]
            if subs:
                subs[-1][2] -= 1
                if subs[-1][2] <= 0:
                    stack.remove(subs[-1])
    if upto >= len(M) and txt.strip():
        # `nombre()` solo en la línea: la `{` o `(` de la siguiente abre la función.
        pending = bool(func_head_re.search(txt.rstrip()))
    return (tuple(tuple(f) for f in stack), tuple(loops), pending)
EXITERS = set()  # `die`/`abort` verificadas del fichero en curso (ver exiting_funcs)
def cut_ok(text, here):
    """Ámbito en el que `text` detiene de verdad el script, o None. `exit` vale en todo el
    fichero salvo dentro de una función con cuerpo `( … )` (solo sale del subshell);
    `die`/`abort` valen como `exit` solo si el fichero (o una librería que carga con
    source) las define con un cuerpo `{ … }` que termina en `exit` y no tiene `return`;
    `return` solo hasta que se cierre la función; `continue`/`break`, hasta que se cierre
    el bucle."""
    frames, loops, _ = here
    subs = [f[1] for f in frames if f[0] == "sub"]
    funcs = [f[1] for f in frames if f[0] in ("func", "sub")]
    if re.search(r'\b(?:' + "|".join(["exit"] + sorted(EXITERS)) + r')\b', text):
        return subs[-1] if subs else "G"
    if funcs and re.search(r'\breturn\b', text):
        return funcs[-1]
    if loops and re.search(r'\b(?:continue|break)\b', text):
        return loops[-1]
    return None
def cuts_flow(tail, ahead, here):
    """Ámbito en el que el fallo de la comprobación corta el flujo hacia el rm, o None."""
    t = tail.lstrip()
    if t.startswith("||"):
        r = t[2:].lstrip()
        m = re.match(r'(exit|return|die|abort|continue|break)\b', r)
        if m:
            return cut_ok(m.group(1), here)
        if r.startswith("{"):
            blk = re.sub(r'\$\{[^}]*\}', '', r + " " + ahead).split("}")[0]
            return cut_ok(blk, here)
        return None
    if t.startswith("&&"):
        r = t[2:]
        if re.search(r'\brm\b', r):
            return "G"
        return cuts_flow(r[r.find("||"):] if "||" in r else "", ahead, here)
    return None
def_re = re.compile(r'(?:\bfunction\s+(die|abort)\b\s*(?:\(\s*\))?|(?<![\w$.\-])(die|abort)\s*\(\s*\))\s*([{(])')
_defs_cache = {}
def defs_in(path):
    if path not in _defs_cache:
        _defs_cache[path] = _defs_in(path)
    return _defs_cache[path]
def _defs_in(path):
    """{nombre: [¿termina en exit?]} de las definiciones de die/abort de un fichero."""
    try:
        with open(path, encoding="utf-8") as fh:
            raw = fh.read().splitlines()
    except (UnicodeDecodeError, OSError):
        return {}
    text = "\n".join(mask(r) for r, h in logical_lines(raw) if not h)
    out = {}
    for m in def_re.finditer(text):
        name = m.group(1) or m.group(2)
        good = False
        if m.group(3) == "{":
            flat = re.sub(r'\$\{[^}]*\}', 'V', text[m.end() - 1:])
            depth, end = 0, None
            for b in brace_re.finditer(flat):
                depth += 1 if b.group(1) == "{" else -1
                if depth == 0:
                    end = b.start(); break
            if end is not None:
                body = flat[1:end]
                stmts = [x.strip() for x in re.split(r'[;\n]', body) if x.strip()]
                good = bool(stmts) and not re.search(r'\breturn\b', body) \
                    and re.fullmatch(r'exit(?:\s+[\w$?\-]+)?', stmts[-1]) is not None
        out.setdefault(name, []).append(good)
    return out
src_re = re.compile(r'^\s*(?:source|\.)\s+(.+?)\s*(?:;|&&|\|\||$)')
def sourced(path, root, depth=0, seen=None):
    """Ficheros (bajo root) que `path` carga con source, de forma transitiva."""
    seen = seen if seen is not None else set()
    res = []
    try:
        with open(path, encoding="utf-8") as fh:
            raw = fh.read().splitlines()
    except (UnicodeDecodeError, OSError):
        return res
    for line, h in logical_lines(raw):
        if h or line.lstrip().startswith("#"):
            continue
        m = src_re.match(line)
        tail = re.findall(r'[\w./\-]+\.sh\b', re.sub(r'\$\{[^}]*\}|\$\w+', '', m.group(1))) if m else []
        if not tail:
            continue
        rel = tail[-1].lstrip("/")
        for b in (os.path.dirname(path), os.path.join(root, "scripts"),
                  os.path.join(root, "scripts", "lib"), root):
            c = os.path.realpath(os.path.join(b, rel))
            if os.path.isfile(c) and c.startswith(os.path.realpath(root) + os.sep) and c not in seen:
                seen.add(c); res.append(c)
                if depth < 3:
                    res += sourced(c, root, depth + 1, seen)
                break
    return res
def exiting_funcs(path, root):
    """Subconjunto de {die, abort} que, con lo que ve este fichero (él mismo y las librerías
    que carga con source, más scripts/lib/path-contain.sh), siempre detiene el script."""
    files = [path] + sourced(path, root)
    lib = os.path.join(root, "scripts", "lib", "path-contain.sh")
    if os.path.isfile(lib) and os.path.realpath(lib) not in [os.path.realpath(f) for f in files]:
        files.append(lib)
    allr = {}
    for f in files:
        for n, g in defs_in(f).items():
            allr.setdefault(n, []).extend(g)
    return {n for n, g in allr.items() if g and all(g)}
asg_a1 = re.compile(r'(?<![\w$.\-])([A-Za-z_]\w*)(?:\[[^\]]*\])?\+?=(?!=)')
asg_a2 = re.compile(r'\$\{([A-Za-z_]\w*)(?:\[[^\]]*\])?:?=')
asg_a3 = [re.compile(r'(?<![\w$])([A-Za-z_]\w*)(?:\+\+|--)(?![\w-])'),
          re.compile(r'(?:\+\+|--)([A-Za-z_]\w*)\b')]
asg_a4 = re.compile(r'(?<![\w$.\-])(?:local|declare|typeset|export|readonly|read|mapfile|readarray|unset|getopts|for|select)\b([^;&|\n]*)')
asg_a5 = re.compile(r'\bprintf\b[^;&|\n]*?\s-v\s*([A-Za-z_]\w*)')
asg_name = re.compile(r'(?<![\w$])([A-Za-z_]\w*)\b')
def assigned(M, L):
    """[(posición, nombre)] de todo lo que pueda reasignar una variable en la orden M.
    `*` = cualquiera (eval). Ante la duda cuenta de más: fallar cerrado."""
    ev = []
    for r in (asg_a1, asg_a5, *asg_a3):
        ev += [(m.start(), m.group(1)) for m in r.finditer(M)]
    # `${x:=…}` suele ir entre comillas: se busca en la línea sin enmascarar.
    ev += [(m.start(), m.group(1)) for m in asg_a2.finditer(L)]
    for m in asg_a4.finditer(M):
        ev += [(m.start(), n.group(1)) for n in asg_name.finditer(m.group(1))]
    ev += [(m.start(), "*") for m in re.finditer(r'(?<![\w$.\-])eval\b', M)]
    return ev
def count_calls(M, L, ahead, st, idx):
    """(posición, variables, ámbito) de las comprobaciones cuyo fallo corta el flujo."""
    found = []
    for m in re.finditer(r'\brequire_contained\b', M):
        s, e = m.start(), m.end()
        here = scan(M, st, s, idx)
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
            # El ámbito del corte se mide con el estado en la comprobación.
            tok = cut_ok(win, here)
        elif pre == "" or pre.endswith("&&"):
            tok = cuts_flow(tail, ahead, here)
        else:
            tok = None
        if tok is not None:
            found.append((s, re.findall(r'\$\{?([A-Za-z_][A-Za-z0-9_]*)', L[e:e + k]), tok))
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
        contained = []  # (variable, ámbito)
        EXITERS.clear()
        # Solo hace falta resolver die/abort si el fichero las usa tras una comprobación.
        if any("require_contained" in r for r, _ in lines) \
                and any(re.search(r'\b(?:die|abort)\b', r) for r, _ in lines):
            EXITERS.update(exiting_funcs(full, root))
        st = ((), (), False)
        for idx, (raw, in_here) in enumerate(lines):
            M = mask(raw)
            line = raw[:len(M)]
            calls = []
            st0 = st
            asg = []
            if not in_here:
                st = scan(M, st0, len(M), idx)
                # Solo cuenta una invocación real (inicio de orden; no comentario,
                # cadena, heredoc ni argumento de echo) cuyo fallo corta el flujo
                # hacia el rm. Un rm en la misma línea tras la comprobación cuenta.
                ahead = " ".join(mask(x[0]) for x in lines[idx + 1:idx + 7])
                calls = count_calls(M, line, ahead, st0, idx)
                asg = assigned(M, line)
            def reasigna(v, lo, hi):
                # ¿alguna asignación a v (o un eval) entre las posiciones lo y hi?
                return any(lo < p < hi and n in (v, "*") for p, n in asg)
            for rm in rm_re.finditer(line):
                v = rm.group(1)
                cur = st0 if in_here else scan(M, st0, rm.start(), idx)
                active = {"G"} | {f[1] for f in cur[0]} | set(cur[1])
                if any(cv == v and tok in active for cv, tok in contained) \
                        and not reasigna(v, -1, rm.start()):
                    continue
                if any(pos < rm.start() and v in vs and tok in active
                       and not reasigna(v, pos, rm.start()) for pos, vs, tok in calls):
                    continue
                pairs.add((rel, v))
            # Una asignación invalida la comprobación previa de esa variable.
            contained = [(cv, tok) for cv, tok in contained if not reasigna(cv, -1, 1 << 30)]
            for pos, vs, tok in calls:
                contained.extend((x, tok) for x in vs if not reasigna(x, pos, 1 << 30))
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
