#!/usr/bin/env bash
# lint-tmp-fijo.sh — ninguna ruta fija nueva en /tmp como destino de escritura.
#
# Un nombre fijo en /tmp (con o sin $$, que es predecible) lo comparten todas las
# ejecuciones y todas las cuentas de la máquina: dos procesos a la vez se pisan
# (carrera de CHANGELOG sobre /tmp/_cl_*, arreglada en #1704) y otra cuenta puede
# plantar antes un enlace simbólico con ese nombre. La forma correcta es
# `d=$(mktemp -d)` con un trap EXIT que borre "$d" y todo dentro de "$d".
#
# Recorre scripts/, .claude/hooks/ y projects/*/scripts: ficheros de shell (*.sh,
# *.bash o shebang de sh/bash/dash/zsh/ksh) y de Python (*.py o shebang python).
# Un literal /tmp/<nombre> o ${TMPDIR:-/tmp}/<nombre> se marca cuando es destino de:
#   shell   >, >>, 2>, &>, tee [-a], mkdir, touch, cp/mv/install/ln (último argumento),
#           curl/wget -o/-O/--output, tar c…f, openssl -out, sed -i, dd of=,
#           sort -o/--output=, rsync (último argumento), git worktree add
#   python  open(…, 'w'|'a'|'x'|'+'), Path(…).mkdir/write_text/write_bytes/touch,
#           os.makedirs(…)   (también en Python incrustado en un heredoc de shell)
#   variable asignada a un valor con ese literal (también `local`, `${X:-/tmp/…}` y
#           variables derivadas `LOG="$DIR/x"`) que luego se escribe con las formas
#           anteriores: se marca la línea de la asignación.
# No marca: plantillas de mktemp (XXX… o argumento de mktemp), $(mktemp -d)/x,
# comentarios, /tmp dentro del texto de echo/printf/log…, cuerpos de `cat <<EOF`,
# lecturas, ni cp/mv con /tmp como origen.
#
# Uso: lint-tmp-fijo.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]
#
# Salida: `fichero:línea:texto` por hallazgo nuevo (texto = línea normalizada), luego
# `BASE: N conocidos`, `NUEVOS: N` y al final `ANALIZADOS: N ficheros` (invariante de
# conteo, L8). Entradas de la lista base que ya no casan: `OBSOLETA: fichero texto` por
# stdout, un ERROR que pide borrarlas y salida 1.
# Lista base: `fichero<TAB>texto normalizado`, sin número de línea.
# Códigos: 0 sin hallazgos nuevos ni entradas obsoletas · 1 hallazgos nuevos o entradas
# obsoletas en la lista base · 2 error (fichero o lista
# ilegible, lista mal formada, ningún fichero que analizar).
#
# Fuera de alcance (no detectado; revisión de seguridad de #1718):
#   - Un fichero que git lista pero no se puede comprobar (directorio sin permiso x) se
#     omite sin error; ANALIZADOS solo vigila el caso de 0.
#   - Un enlace simbólico (a fichero o directorio) dentro del alcance sale 2: no se sigue
#     ni se omite (auditoría de Codex 2026-12-11).
# Lo que hace cumplir la CI: la fila de `validate-ci-local.sh --fresh-only --quick`
# («Generated artifacts fresh») ejecuta este lint y falla con salida 1 ante una ruta
# fija nueva o ante una entrada obsoleta de la lista base. La suite
# tests/test-lint-tmp-fijo.bats NO se ejecuta en CI; no se confía en ella para esto.
#
# Límites: análisis textual por línea. Un literal pasado como argumento a una función
# que escribe dentro (adb_screenshot /tmp/x.png) no se ve; uno en un mensaje que no
# empieza por echo/printf/log… sí cuenta (falso positivo posible, se congela en la base).

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

exec python3 -I - "$SCRIPT_DIR" "$@" <<'PY'
import os, re, subprocess, sys
from collections import Counter

script_dir, args = sys.argv[1], sys.argv[2:]
root = os.path.dirname(script_dir)
baseline = os.path.join(script_dir, "lint-tmp-fijo.baseline")
use_baseline, emit = True, False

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
        print("uso: lint-tmp-fijo.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]")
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

def relevant(rel):
    """¿rel es el alcance, un ancestro suyo o algo dentro? Un enlace ahí lo esconde."""
    p = rel.split("/")
    return (p[0] == "scripts" or (p[0] == ".claude" and (len(p) == 1 or p[1] == "hooks"))
            or (p[0] == "projects" and (len(p) <= 2 or p[2] == "scripts")))

_linkcache = {}
def link_in_chain(rel):
    """Primer componente de rel (de la raíz hacia dentro) que es enlace y es relevante."""
    p = rel.split("/")
    for k in range(1, len(p) + 1):
        sub = "/".join(p[:k])
        if sub not in _linkcache:
            _linkcache[sub] = relevant(sub) and os.path.islink(os.path.join(root, sub))
        if _linkcache[sub]:
            return sub
    return None

def candidates():
    top = subprocess.run(["git", "-C", root, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True)
    if top.returncode == 0 and os.path.realpath(top.stdout.strip()) == root:
        # git no lista nada tras un enlace de pathspec (.claude/hooks con .claude enlace):
        # los ancestros fijos se comprueban antes de preguntar a git.
        for fixed in ("scripts", ".claude", ".claude/hooks", "projects"):
            bad = link_in_chain(fixed)
            if bad:
                die(f"enlace simbólico en el alcance (no se sigue ni se omite): {bad}")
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
            # os.walk no entra en enlaces a directorio: un enlace en el alcance
            # esconderia scripts enteros. Fail-closed.
            for d in dirs:
                drel = os.path.relpath(os.path.join(dirpath, d), root).replace(os.sep, "/")
                if os.path.islink(os.path.join(dirpath, d)) and relevant(drel):
                    die(f"enlace simbólico en el alcance (no se sigue ni se omite): {drel}")
            for f in sorted(files):
                rels.append(os.path.relpath(os.path.join(dirpath, f), root).replace(os.sep, "/"))
    for rel in rels:
        full = os.path.join(root, rel)
        bad = link_in_chain(rel)
        if bad:
            die(f"enlace simbólico en el alcance (no se sigue ni se omite): {bad}")
        if in_scope(rel) and os.path.isfile(full):
            yield rel, full

SH_BANG = re.compile(rb"^#!.*[/ ](ba|da|z|k)?sh(\s|$)")
PY_BANG = re.compile(rb"^#!.*[/ ]python[0-9.]*(\s|$)")
def kind(rel, full):
    if rel.endswith((".sh", ".bash")):
        return "sh"
    if rel.endswith(".py"):
        return "py"
    try:
        with open(full, "rb") as fh:
            first = fh.readline(256)
    except OSError as e:
        die(f"no se pudo leer {rel}: {e.strerror}")
    if SH_BANG.match(first):
        return "sh"
    if PY_BANG.match(first):
        return "py"
    return None

# ---------------------------------------------------------------- patrones
NAMECH = r"[A-Za-z0-9_.@%+-]"
TAIL = r"(?:[A-Za-z0-9_.@%+/-]|\$\$|\$\{[^}\s'\"]*\}?|\$[A-Za-z_]\w*)*"
LIT = re.compile(r"(?:/tmp/|\$\{TMPDIR:-/tmp\}/)(?:\$\$|" + NAMECH + ")" + TAIL)
MKTEMP_BEFORE = re.compile(r"\bmktemp\b[^;|&)]*$")
MSG_CMD = re.compile(r"^(?:echo|printf|log\w*|_log\w*|warn\w*|info|err|error|die|msg|note|say|"
                     r"fail|ok|pass|skip|print\w*|debug)$")
REDIR = re.compile(r"(?:^|[^<>=-])(?:[0-9]|&)?>>?\|?\s*$")
CMD_PREFIX = re.compile(r"^(?:sudo|command|nohup|exec|env|then|do|else|if|elif|while|until|time|!)\s+")
DEST_LAST = re.compile(r"^[\"']?\s*(?:$|[;&|)]|[0-9]?>)")
PY_OPEN_MODE = r"[^)]*,\s*(?:mode\s*=\s*)?[fbr]*[\"'][^\"']*[wax+]"

def excluded(lit, pre):
    return "XXX" in lit or MKTEMP_BEFORE.search(pre) is not None

def quote_state(line):
    """Por posición: None fuera de comillas o el índice de la comilla que abrió."""
    st, q, opened = [], None, None
    k = 0
    while k < len(line):
        c = line[k]
        st.append(opened)
        if q is None:
            if c == "\\":
                st.append(None)
                k += 2
                continue
            if c in "'\"":
                q, opened = c, k
        elif c == q:
            q, opened = None, None
        elif q == '"' and c == "\\":
            st.append(opened)
            k += 2
            continue
        k += 1
    st.append(opened)
    return st[:len(line) + 1]

def strip_comment(line):
    st = quote_state(line)
    for k, c in enumerate(line):
        if c == "#" and st[k] is None and (k == 0 or line[k - 1] in " \t;"):
            return line[:k]
    return line

SEP = re.compile(r"[;|&`]|(?<!\$)(?<!\$\()[({]")
def segment(pre):
    cuts = [m.end() for m in SEP.finditer(pre)]
    seg = pre[cuts[-1]:] if cuts else pre
    seg = seg.lstrip(" \t\"'")
    while True:
        m = CMD_PREFIX.match(seg)
        if not m:
            break
        seg = seg[m.end():]
    return seg

def first_word(seg):
    m = re.match(r"[A-Za-z_][\w.-]*", seg)
    return m.group(0) if m else ""

def is_write(line, s, e, st):
    """¿El token line[s:e] es destino de escritura en esta línea de shell?"""
    pre = line[:s]
    post = line[e:]
    pre_nq = pre[:-1] if pre.endswith(("'", '"')) else pre
    q = st[s] if s < len(st) else None
    seg = segment(pre_nq)
    cmd = first_word(seg)
    # dentro del texto de un mensaje (no como argumento citado por sí solo)
    if q is not None and q != s - 1:
        outer = segment(line[:q])
        if MSG_CMD.match(first_word(outer)):
            return False
    if REDIR.search(pre_nq):
        return True
    if cmd in ("tee", "mkdir", "touch"):
        return True
    if cmd in ("cp", "mv", "install", "ln", "rsync") and DEST_LAST.match(post):
        return True
    if cmd == "dd" and re.search(r"(?:^|\s)of=[\"']?$", pre_nq):
        return True
    if cmd == "sort" and re.search(r"(?:\s-o\s*|\s--output=)[\"']?$", pre_nq):
        return True
    if cmd == "git" and re.search(r"\bworktree\s+add\s+(?:-\S+\s+(?:[^-\s]\S*\s+)?)*[\"']?$", pre_nq):
        return True
    # -o/--output: en curl, wget y openssl, o en la continuación (`\`) de una orden larga
    if re.search(r"(?:^|\s)(?:-o|--output|-O|-out)[ =]\s*$", pre_nq) and (
            cmd in ("curl", "wget", "openssl") or seg.startswith("-")):
        return True
    if cmd == "tar" and re.search(r"\s-?[A-Za-z]*c[A-Za-z]*f\s+$", pre_nq):
        return True
    if cmd == "sed" and re.search(r"\s-i\b", seg):
        return True
    return False

def py_direct(line):
    for m in re.finditer(r"open\(\s*[fbr]*[\"'](" + LIT.pattern + r")[\"']" + PY_OPEN_MODE, line):
        if not excluded(m.group(1), ""):
            return True
    for m in re.finditer(r"Path\(\s*[fbr]*[\"'](" + LIT.pattern + r")[\"']\s*\)\s*\."
                         r"(?:mkdir|write_text|write_bytes|touch)\(", line):
        if not excluded(m.group(1), ""):
            return True
    for m in re.finditer(r"os\.makedirs\(\s*[fbr]*[\"'](" + LIT.pattern + r")", line):
        if not excluded(m.group(1), ""):
            return True
    return False

def norm(s):
    return " ".join(s.split())

SH_ASSIGN = re.compile(r"(?:^|(?<=[\s;&(]))(?:(?:local|export|readonly|declare|typeset)\s+(?:-\w+\s+)*)?"
                       r"([A-Za-z_]\w*)=")
HEREDOC = re.compile(r"(?<!<)<<-?\s*([\"']?)([A-Za-z_]\w*)\1")

def sh_lines(text):
    """Líneas de código (n, línea sin comentario); salta cuerpos de `cat <<TAG`."""
    out, tag, skip = [], None, False
    for n, raw in enumerate(text.split("\n"), 1):
        if tag is not None:
            if raw.strip() == tag:
                tag = None
            elif not skip and not raw.lstrip().startswith("#"):
                out.append((n, raw))
            continue
        if raw.lstrip().startswith("#"):
            continue
        line = strip_comment(raw)
        m = HEREDOC.search(line)
        if m:
            tag = m.group(2)
            skip = first_word(segment(line[:m.start()])) == "cat"
        out.append((n, line))
    return out

def inside_subst(pre):
    depth = 0
    for m in re.finditer(r"\$\(|\(|\)", pre):
        if m.group(0) in ("$(", "("):
            depth += 1
        elif depth:
            depth -= 1
    return depth > 0

def scan_sh(rel, text):
    lines = sh_lines(text)
    hits = set()
    taint = {}                       # var -> set(líneas de origen)
    assigns = []                     # (n, var, valor)
    for n, line in lines:
        st = quote_state(line)
        for m in LIT.finditer(line):
            if excluded(m.group(0), line[:m.start()]):
                continue
            if is_write(line, m.start(), m.end(), st):
                hits.add(n)
        if py_direct(line):
            hits.add(n)
        ms = list(SH_ASSIGN.finditer(line))
        for k, m in enumerate(ms):
            end = ms[k + 1].start() if k + 1 < len(ms) else len(line)
            assigns.append((n, m.group(1), line[m.end():end]))
    for n, var, val in assigns:
        for m in LIT.finditer(val):
            pre = val[:m.start()]
            if excluded(m.group(0), pre):
                continue
            # dentro de $(…) el literal solo es el valor si lo imprime echo/printf (`|| echo /tmp/x`)
            if inside_subst(pre) and first_word(segment(pre)) not in ("echo", "printf"):
                continue
            taint.setdefault(var, set()).add(n)
    changed = True
    while changed:
        changed = False
        for n, var, val in assigns:
            for src in list(taint):
                if src != var and re.search(r"\$\{?" + re.escape(src) + r"\b", val):
                    before = len(taint.setdefault(var, set()))
                    taint[var] |= taint[src]
                    changed |= len(taint[var]) != before
    for var, origins in taint.items():
        rx = re.compile(r"\$\{?" + re.escape(var) + r"\b\}?(?:[A-Za-z0-9_.@%+/-]|\$\{?\w+\}?)*")
        written = False
        for n, line in lines:
            st = quote_state(line)
            for m in rx.finditer(line):
                if is_write(line, m.start(), m.end(), st):
                    written = True
                    break
            if written:
                break
        if written:
            hits |= origins
    return hits

PY_ASSIGN = re.compile(r"^\s*([A-Za-z_][\w.]*)\s*(?::[^=]+)?=(?!=)\s*(.*)$")
def scan_py(rel, text):
    lines = [(n, l) for n, l in enumerate(text.split("\n"), 1) if not l.lstrip().startswith("#")]
    hits = {n for n, l in lines if py_direct(l)}
    taint = {}
    assigns = []
    for n, l in lines:
        m = PY_ASSIGN.match(l)
        if m:
            assigns.append((n, m.group(1), m.group(2)))
    for n, var, val in assigns:
        for m in re.finditer(r"[\"'](" + LIT.pattern + r")", val):
            if not excluded(m.group(1), ""):
                taint.setdefault(var, set()).add(n)
    changed = True
    while changed:
        changed = False
        for n, var, val in assigns:
            for src in list(taint):
                if src != var and re.search(r"(?<![\w.])" + re.escape(src) + r"\b", val):
                    before = len(taint.setdefault(var, set()))
                    taint[var] |= taint[src]
                    changed |= len(taint[var]) != before
    for var, origins in taint.items():
        v = re.escape(var)
        rx = re.compile(r"open\(\s*" + v + r"\b" + PY_OPEN_MODE + r"|(?<![\w.])" + v +
                        r"\.(?:mkdir|write_text|write_bytes|touch)\(|os\.makedirs\(\s*" + v + r"\b|"
                        r"(?<![\w.])" + v + r"\.open\(\s*[\"'][^\"']*[wax+]")
        if any(rx.search(l) for _, l in lines):
            hits |= origins
    return hits

findings, analyzed = [], 0
for rel, full in candidates():
    k = kind(rel, full)
    if k is None:
        continue
    try:
        with open(full, "rb") as fh:
            text = fh.read().decode("utf-8", "replace")
    except OSError as e:
        die(f"no se pudo leer {rel}: {e.strerror}")
    analyzed += 1
    if "/tmp" not in text:
        continue
    hits = scan_sh(rel, text) if k == "sh" else scan_py(rel, text)
    src = text.split("\n")
    findings.extend((rel, n, norm(src[n - 1])) for n in sorted(hits))

if analyzed == 0:
    die(f"ningún fichero de shell o Python que analizar en {root}")

if emit:
    for rel, n, txt in sorted(findings, key=lambda f: (f[0], f[2])):
        print(f"{rel}\t{txt}")
    print(f"ANALIZADOS: {analyzed} ficheros", file=sys.stderr)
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
        if len(parts) != 2 or not all(parts):
            die(f"lista base mal formada en la línea {k}: {line!r}")
        base[(parts[0], norm(parts[1]))] += 1

new, known = [], 0
for rel, n, txt in findings:
    key = (rel, txt)
    if base[key] > 0:
        base[key] -= 1
        known += 1
    else:
        new.append(f"{rel}:{n}:{txt}")

for line in new:
    print(line)
stale = 0
for (rel, txt), left in sorted(base.items()):
    for _ in range(left):
        stale += 1
        print(f"OBSOLETA: {rel} {txt}")
if stale:
    print(f"ERROR: {stale} entrada(s) de la lista base ya no casan con nada en el árbol: "
          "borra esas líneas de la lista base (solo se recorta, nunca se amplía).")
if use_baseline:
    print(f"BASE: {known} conocidos")
print(f"NUEVOS: {len(new)}")
print(f"ANALIZADOS: {analyzed} ficheros")
sys.exit(1 if (new or stale) else 0)
PY
