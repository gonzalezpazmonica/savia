#!/usr/bin/env bash
# lint-aritmetica-sin-uint.sh — ningún dato externo entra en aritmética de bash sin validar.
#
# Lección de seguridad L1, regla comprobable 2. `$(( ))`, `(( ))`, `let` y
# `[[ a -gt b ]]` evalúan subíndices de array: con c='HOME[$(cmd)]', `$((100 - c))`
# ejecuta cmd (caso real 814d3d18c^:scripts/court-review.sh:90-91).
# Recorre los ficheros de shell de scripts/, .claude/hooks/ y projects/*/scripts
# (*.sh, *.bash o shebang de sh/bash/dash/zsh/ksh) y marca una variable que entra en
# `$(( ))`, `(( ))`, `let` o en un operando de `[ ]`/`[[ ]]` con -lt|-le|-gt|-ge|-eq|-ne
# cuando, dentro de la misma función (o del cuerpo principal), viene de:
#   - un argumento: `$1…$9`, `${N}`, `${N:-…}` (también usado directamente);
#   - el entorno: `${VAR:-…}`, `${VAR-…}`, `${VAR:=…}` (también usado directamente);
#   - la salida de una orden: `$(cat|jq|grep|awk|sed|head|tail …)`, `$(<f)` o
#     acentos graves, salvo que la última etapa sea `wc` o `grep -c`;
#   - otra variable marcada (`y="$x"`);
# y no ha pasado antes (posición en el fichero) por `require_uint`, `_require_uint`,
# `[[ $v =~ <regex> ]]` con la regex anclada `^…$` y de solo dígitos (clases de
# dígitos, `-`, `\.`, `[.]`, cuantificadores, `|`, paréntesis), o `$VAR` cuyas
# asignaciones en el fichero son todas así (`^[0-9]+$`, `^-?[0-9]+(\.[0-9]+)?$`), o
# `case $v in … *[!0-9]* …` sobre esa variable. Una reasignación sin origen externo
# la limpia.
#
# Alcance y amenaza (L11): ACCIDENTAL, no adversario. Es un análisis léxico
# aproximado, línea a línea y por función; sirve para que un caso nuevo no entre
# por descuido, no para probar que un fichero es seguro. No ve:
#   - variables globales marcadas en el cuerpo principal y usadas dentro de una
#     función (ni al revés), ni el flujo entre funciones (argumentos que se pasan);
#   - `read`, `for x in $(…)`, `mapfile`, `getopts`/`$OPTARG`, `shift` (tras un
#     shift `$1` sigue contando como argumento), ni variables de entorno sin `:-`;
#   - subíndices de array (`a[$x]=…`, `${a[$x]}`), que también son aritmética;
#   - validadores con otro nombre (`is_uint`) o aplicados a otra variable, como la
#     de un bucle `for t in "$A" "$B"` (falso positivo, se congela en la lista base);
#   - que el validador corte de verdad (un `[[ =~ ]]` cuyo resultado se ignora
#     cuenta como validación), ni ramas: valida en orden textual;
#   - un segundo `=~` dentro del mismo `[[ a =~ r && b =~ r ]]` (solo cuenta el que
#     sigue a `[[`; falso positivo: valida cada variable en su propio `[[ ]]`);
#   - funciones anidadas (se funden con la exterior) ni funciones cuyo `}` de cierre
#     no está a la misma sangría que su cabecera (llegan hasta el fin del fichero);
#   - código dentro de cadenas (`python3 -c "…"`): se lee como shell (falso positivo
#     posible, se congela en la lista base). El cuerpo de un heredoc citado no
#     cuenta; en uno sin citar solo cuenta `$(( ))`.
#
# Uso: lint-aritmetica-sin-uint.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]
#
# Salida: `fichero:línea:variable:texto` por hallazgo nuevo (texto = línea
# normalizada), `BASE: N conocidos`, `NUEVOS: N` y al final
# `ANALIZADOS: N ficheros, M funciones` (invariante de conteo, L8). Entradas de la
# lista base que ya no casan: AVISO por stderr, no fallo. --emit-baseline imprime
# todos los hallazgos en formato de lista.
# Lista base: `fichero<TAB>variable<TAB>texto normalizado`, sin número de línea.
# Códigos: 0 sin hallazgos nuevos · 1 hallazgos nuevos · 2 error (fichero o lista
# ilegible, lista mal formada, ningún fichero que analizar): falla cerrado.

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

exec python3 - "$SCRIPT_DIR" "$@" <<'PY'
import os, re, subprocess, sys
from collections import Counter

script_dir, args = sys.argv[1], sys.argv[2:]
root = os.path.dirname(script_dir)
baseline = os.path.join(script_dir, "lint-aritmetica-sin-uint.baseline")
use_baseline, emit = True, False
USAGE = "uso: lint-aritmetica-sin-uint.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]"

def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)

i = 0
while i < len(args):
    a = args[i]
    if a in ("--root", "--baseline"):
        if i + 1 >= len(args):
            die(f"{a} necesita un valor")
        if a == "--root":
            root = args[i + 1]
        else:
            baseline = args[i + 1]
        i += 2
        continue
    if a == "--no-baseline":
        use_baseline = False
    elif a == "--emit-baseline":
        emit, use_baseline = True, False
    elif a in ("-h", "--help"):
        print(USAGE)
        sys.exit(0)
    else:
        die(f"opción desconocida: {a}")
    i += 1

root = os.path.realpath(root)
if not os.path.isdir(root):
    die(f"--root no es un directorio: {root}")

def in_scope(rel):
    p = rel.split("/")
    return ((p[0] == "scripts" and len(p) > 1) or (p[:2] == [".claude", "hooks"] and len(p) > 2)
            or (p[0] == "projects" and len(p) > 3 and p[2] == "scripts"))

def candidates():
    top = subprocess.run(["git", "-C", root, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True)
    if top.returncode == 0 and os.path.realpath(top.stdout.strip()) == root:
        ls = subprocess.run(["git", "-C", root, "ls-files", "-z", "-co", "--exclude-standard",
                             "--", "scripts", ".claude/hooks", "projects"], capture_output=True)
        if ls.returncode != 0:
            die("git ls-files falló")
        rels = sorted({r for r in ls.stdout.decode("utf-8", "surrogateescape").split("\0") if r})
    else:
        rels = []
        def onerr(e):
            die(f"no se pudo leer el directorio {e.filename}: {e.strerror}")
        for dirpath, dirs, files in os.walk(root, onerror=onerr):
            dirs.sort()
            for f in files:
                rels.append(os.path.relpath(os.path.join(dirpath, f), root).replace(os.sep, "/"))
    for rel in rels:
        full = os.path.join(root, rel)
        if in_scope(rel) and os.path.isfile(full) and not os.path.islink(full):
            yield rel, full

SHEBANG = re.compile(rb"^#!.*[/ ](ba|da|z|k)?sh(\s|$)")
def is_shell(rel, full):
    if rel.endswith((".sh", ".bash")):
        return True
    try:
        with open(full, "rb") as fh:
            return bool(SHEBANG.match(fh.readline(256)))
    except OSError as e:
        die(f"no se pudo leer {rel}: {e.strerror}")

def norm(s):
    return " ".join(s.split())

# ---------------------------------------------------------------- léxico mínimo
def skip_balanced(s, j, open_, close):
    """s[j] es el primer carácter tras el delimitador de apertura; devuelve el índice
    tras el cierre (o len(s) si no cierra en la línea)."""
    depth = 1
    while j < len(s):
        c = s[j]
        if c == "\\":
            j += 2
            continue
        if c == "'" and open_ != "{":
            k = s.find("'", j + 1)
            j = len(s) if k < 0 else k + 1
            continue
        if c == open_:
            depth += 1
        elif c == close:
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return len(s)

STOP = set(" \t;&|)<>")
def read_word(s, j):
    """Fin de la palabra de shell que empieza en j."""
    while j < len(s):
        c = s[j]
        if c == "\\":
            j += 2
        elif c == "'":
            k = s.find("'", j + 1)
            j = len(s) if k < 0 else k + 1
        elif c == '"':
            j += 1
            while j < len(s) and s[j] != '"':
                if s[j] == "\\":
                    j += 2
                elif s.startswith("$(", j):
                    j = skip_balanced(s, j + 2, "(", ")")
                elif s.startswith("${", j):
                    j = skip_balanced(s, j + 2, "{", "}")
                else:
                    j += 1
            j += 1
        elif s.startswith("$(", j):
            j = skip_balanced(s, j + 2, "(", ")")
        elif s.startswith("${", j):
            j = skip_balanced(s, j + 2, "{", "}")
        elif c == "`":
            k = s.find("`", j + 1)
            j = len(s) if k < 0 else k + 1
        elif c in STOP:
            break
        else:
            j += 1
    return min(j, len(s))

def arith_regions(s):
    """[(inicio, fin, texto interior)] de cada $(( … )) y (( … )) de la línea."""
    out, j = [], 0
    while True:
        k = s.find("((", j)
        if k < 0:
            return out
        end = skip_balanced(s, k + 2, "(", ")")
        # skip_balanced cierra el primer «(»; el segundo «)» cierra el exterior
        if end < len(s) and s[end] == ")":
            out.append((k, end + 1, s[k + 2:end - 1]))
            j = end + 1
        else:
            out.append((k, end, s[k + 2:end]))
            j = end

TAINT_CMDS = {"cat", "jq", "grep", "egrep", "fgrep", "awk", "gawk", "sed", "head", "tail"}
WRAPPERS = {"command", "builtin", "env", "nice", "sudo"}
def stage_cmd(stage):
    w = stage.split()
    while w and (re.match(r"^[A-Za-z_]\w*=", w[0]) or w[0] in WRAPPERS):
        w = w[1:]
    if len(w) >= 2 and w[0] == "timeout":
        w = w[2:]
    return (w[0] if w else ""), w

def subst_tainted(body):
    body = body.strip()
    if body.startswith("<"):
        return True
    stages = [st for st in re.split(r"(?<!\|)\|(?!\|)", body)]
    cmds = [stage_cmd(st) for st in stages]
    last, lw = cmds[-1]
    if last == "wc" or (last in ("grep", "egrep", "fgrep") and any(re.match(r"^-[A-Za-z]*c", x) for x in lw[1:])):
        return False
    return any(c in TAINT_CMDS for c, _ in cmds)

def strip_arith(v):
    out, j = [], 0
    for a, b, _ in arith_regions(v):
        out.append(v[j:a])
        j = b
    out.append(v[j:])
    return "".join(out)

POS = re.compile(r"\$(?:([1-9])|\{([1-9])[}:\-=+?])")
ENVDEF = re.compile(r"\$\{([A-Za-z_]\w*):?[-=]")
SIMPLE = re.compile(r'^"?\$(?:\{([A-Za-z_]\w*)\}|([A-Za-z_]\w*))"?$')

def classify(value, state):
    """True si el valor trae dato externo."""
    v = strip_arith(value)
    j = 0
    while j < len(v):
        if v.startswith("$(", j):
            e = skip_balanced(v, j + 2, "(", ")")
            if subst_tainted(v[j + 2:e - 1]):
                return True
            j = e
        elif v[j] == "`":
            k = v.find("`", j + 1)
            k = len(v) if k < 0 else k
            if subst_tainted(v[j + 1:k]):
                return True
            j = k + 1
        else:
            j += 1
    if POS.search(v) or ENVDEF.search(v):
        return True
    m = SIMPLE.match(v)
    if m:
        return state.get(m.group(1) or m.group(2)) == "T"
    return False

ASSIGN = re.compile(r"(?:^|(?<=[\s;&|(]))([A-Za-z_]\w*)=(?!=)")
VALID_FN = re.compile(r"(?:^|(?<=[\s;&|(!]))_?require_uint\s+\S+\s+\"?\$\{?([A-Za-z_]\w*|[1-9])")
VALID_RE = re.compile(r"\[\[\s*(?:!\s*)?\"?\$\{?([A-Za-z_]\w*|[1-9])\}?\"?\s*=~\s*(\S+)")
# Regex de validador (r1 P2-2): anclada ^…$ y sin admitir más que dígitos, signo,
# punto decimal escapado o en clase, y separadores; `$VAR` solo si todas sus
# asignaciones literales en el fichero cumplen lo mismo (y hay al menos una).
RX_CLASS = re.compile(r"\[(?:[0-9.]|[0-9]-[0-9]|\[:digit:\])+\]")
RX_ATOM = re.compile(r"\\\.|[0-9]|-|[+*?|()]|\{[0-9]+(?:,[0-9]*)?\}")
RX_VAR = re.compile(r"^\$\{?([A-Za-z_]\w*)\}?$")

def digit_regex(rx):
    if len(rx) >= 2 and rx[0] == rx[-1] and rx[0] in "'\"":
        rx = rx[1:-1]
    if len(rx) < 3 or rx[0] != "^" or rx[-1] != "$":
        return False
    body, i = rx[1:-1], 0
    while i < len(body):
        m = RX_CLASS.match(body, i) or RX_ATOM.match(body, i)
        if not m:
            return False
        i = m.end()
    return True

def regex_validates(rx, text):
    v = RX_VAR.match(rx.strip("\""))
    if not v:
        return digit_regex(rx)
    vals = re.findall(r"(?:^|(?<=[\s;&|(]))" + re.escape(v.group(1)) + r"=(\S+)", text, re.M)
    return bool(vals) and all(digit_regex(x) for x in vals)
CASE = re.compile(r"\bcase\s+\"?\$\{?([A-Za-z_]\w*|[1-9])\}?\"?\s+in\b")
CASE_DIGIT = re.compile(r"\[[!^](?:0-9|\[:digit:\])\]")
LET = re.compile(r"(?:^\s*|[;&|(]\s*|\b(?:then|do|else)\s+)let\s+([^;&|]*)")
TESTOP = re.compile(r"\s-(?:lt|le|gt|ge|eq|ne)\s")
REF = re.compile(r"\$(?:\{(#?)([A-Za-z_]\w*|[1-9])([^}]*)\}|([A-Za-z_]\w*|[1-9]))")
BARE = re.compile(r"(?<![\w$#{.])([A-Za-z_]\w*)(?![\w(])")
FUNC = re.compile(r"^(\s*)(?:function\s+([\w:.@-]+)\s*(?:\(\))?|([\w:.@-]+)\s*\(\))\s*(\{.*)?$")
HEREDOC = re.compile(r"<<(-?)\s*(?:(['\"])(\w+)\2|\\(\w+)|(\w+))")

def refs(text, bare):
    """[(nombre, posición, directo)] de las variables de un trozo aritmético."""
    out = []
    for m in REF.finditer(text):
        if m.group(1):
            continue
        name = m.group(2) or m.group(4)
        direct = name.isdigit() or bool(m.group(3) and re.match(r":?[-=]", m.group(3)))
        out.append((name, m.start(), direct))
    if bare:
        masked = REF.sub(lambda m: " " * len(m.group(0)), text)
        for m in BARE.finditer(masked):
            out.append((m.group(1), m.start(), False))
    return out

def operand_around(s, k, after):
    """Palabra antes (after=False) o después del operador de test en k."""
    if after:
        j = k
        while j < len(s) and s[j] in " \t":
            j += 1
        return j, s[j:read_word(s, j)]
    j = k
    while j > 0 and s[j - 1] in " \t":
        j -= 1
    e = j
    while j > 0 and s[j - 1] not in " \t[(!":
        j -= 1
    return j, s[j:e]

def line_events(line, unquoted_heredoc, text=""):
    """Eventos (posición, orden, tipo, nombre, extra) de una línea de código."""
    ev = []
    for a, b, inner in arith_regions(line):
        if unquoted_heredoc and (a == 0 or line[a - 1] != "$"):
            continue
        for name, p, direct in refs(inner, True):
            ev.append((a + 2 + p, 1, "use", name, direct))
    if unquoted_heredoc:
        return ev
    m = LET.search(line)
    if m:
        for name, p, direct in refs(m.group(1), True):
            ev.append((m.start(1) + p, 1, "use", name, direct))
    for m in TESTOP.finditer(line):
        for after in (False, True):
            pos, word = operand_around(line, m.end() if after else m.start(), after)
            for name, p, direct in refs(word, False):
                ev.append((pos + p, 1, "use", name, direct))
    for m in VALID_FN.finditer(line):
        ev.append((m.start(), 0, "valid", m.group(1), None))
    for m in VALID_RE.finditer(line):
        if regex_validates(re.sub(r"\]\]$", "", m.group(2)), text):
            ev.append((m.start(), 0, "valid", m.group(1), None))
    for m in ASSIGN.finditer(line):
        end = read_word(line, m.end())
        ev.append((end, 2, "assign", m.group(1), line[m.end():end]))
    return ev

def scan(rel, text):
    lines = text.split("\n")
    n = len(lines)
    owner = [None] * n          # índice de función de cada línea; None = cuerpo principal
    skip = [False] * n          # comentario o cuerpo de heredoc citado
    uq = [False] * n            # cuerpo de heredoc sin citar
    funcs = 0
    k = 0
    while k < n:
        line = lines[k]
        hd = None if line.lstrip().startswith("#") else HEREDOC.search(line)
        if hd:
            tag = hd.group(3) or hd.group(4) or hd.group(5)
            quoted = not hd.group(5)
            j = k + 1
            while j < n and (lines[j].lstrip("\t") if hd.group(1) else lines[j]) != tag:
                if quoted:
                    skip[j] = True
                else:
                    uq[j] = True
                j += 1
            if j < n:
                skip[j] = True
        k += 1
    for k, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            skip[k] = True
    k = 0
    while k < n:
        m = None if skip[k] or uq[k] else FUNC.match(lines[k])
        if m and owner[k] is None:
            funcs += 1
            fid = funcs
            owner[k] = fid
            rest = m.group(4) or ""
            if "}" in rest and rest.rstrip().endswith("}"):
                k += 1
                continue
            close = re.compile("^" + re.escape(m.group(1)) + r"\}")
            j = k + 1
            while j < n:
                owner[j] = fid
                if not skip[j] and not uq[j] and close.match(lines[j]):
                    break
                j += 1
            k = j + 1
            continue
        k += 1
    states = {}
    found = []
    for k, line in enumerate(lines):
        if skip[k]:
            continue
        state = states.setdefault(owner[k], {})
        ev = line_events(line, uq[k], text)
        for cm in ([] if uq[k] else CASE.finditer(line)):
            window = "\n".join(lines[k:k + 7])
            if CASE_DIGIT.search(window):
                ev.append((cm.start(), 0, "valid", cm.group(1), None))
        seen = set()
        for pos, _, kind, name, extra in sorted(ev, key=lambda e: (e[0], e[1])):
            if kind == "valid":
                state[name] = "C"
            elif kind == "assign":
                state[name] = "T" if classify(extra, state) else "C"
            else:
                st = state.get(name)
                bad = st == "T" or (st is None and extra)
                if bad and name not in seen:
                    seen.add(name)
                    found.append((rel, k + 1, name, norm(line)))
    return found, funcs

findings, analyzed, nfuncs = [], 0, 0
for rel, full in candidates():
    if not is_shell(rel, full):
        continue
    try:
        with open(full, "rb") as fh:
            text = fh.read().decode("utf-8", "replace")
    except OSError as e:
        die(f"no se pudo leer {rel}: {e.strerror}")
    analyzed += 1
    f, nf = scan(rel, text)
    findings.extend(f)
    nfuncs += nf

if analyzed == 0:
    die(f"ningún fichero de shell que analizar en {root}")
summary = f"ANALIZADOS: {analyzed} ficheros, {nfuncs} funciones"

if emit:
    for rel, n, name, txt in sorted(findings, key=lambda f: (f[0], f[3], f[2])):
        print(f"{rel}\t{name}\t{txt}")
    print(summary, file=sys.stderr)
    sys.exit(0)

base = Counter()
if use_baseline:
    try:
        with open(baseline, encoding="utf-8") as fh:
            raw = fh.read().split("\n")
    except OSError as e:
        die(f"no se pudo leer la lista base {baseline}: {e.strerror}")
    for k, line in enumerate(raw, 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not all(parts):
            die(f"lista base mal formada en la línea {k}: {line!r}")
        base[(parts[0], parts[1], norm(parts[2]))] += 1

new, known = [], 0
for rel, n, name, txt in findings:
    key = (rel, name, txt)
    if base[key] > 0:
        base[key] -= 1
        known += 1
    else:
        new.append(f"{rel}:{n}:{name}:{txt}")

for line in new:
    print(line)
for (rel, name, txt), left in sorted(base.items()):
    for _ in range(left):
        print(f"AVISO: entrada de la lista base que ya no casa: {rel} {name} {txt}", file=sys.stderr)
if use_baseline:
    print(f"BASE: {known} conocidos")
print(f"NUEVOS: {len(new)}")
print(summary)
sys.exit(1 if new else 0)
PY
