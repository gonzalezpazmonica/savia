#!/usr/bin/env bash
# lint-dato-en-programa.sh — un dato nunca forma parte del texto de un programa.
#
# Lecciones de seguridad L2 y L3: un valor de bash interpolado dentro del código
# que otro intérprete va a ejecutar convierte una comilla del dato en código.
# Recorre los ficheros de shell de scripts/, .claude/hooks/ y projects/*/scripts
# (*.sh, *.bash o shebang de sh/bash/dash/zsh/ksh) y marca:
#
#   L2-python-c  python[3] -c "…$x…"   cuerpo entre comillas dobles con $ seguido
#                                       de nombre, {, (, dígito, @ o *
#   L3-shell-c   bash|sh|dash|zsh|ksh -c "…$x…"   (mismo criterio; cuentan las
#                opciones cortas, las largas y las que llevan argumento antes de -c)
#   L3-eval      eval con $ en su argumento (también tras command o builtin)
#   L3-source    source <(…$…) / . <(…$…)
#
# Forma correcta: `python3 - "$a" <<'PY'` con sys.argv; `bash -c 'f "$@"' _ "$arg"`
# con `export -f f`; comillas simples sin $ interpolado.
#
# Uso: lint-dato-en-programa.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]
#      lint-dato-en-programa.sh [--root DIR] [--baseline FILE] --baseline-shrinks-from REF
#
# --baseline-shrinks-from REF: no analiza; compara la lista base con la de REF y sale 1
# con `CRECE: clase fichero texto` por cada entrada que no estaba (la lista solo encoge).
# REF sin lista base (alta del lint) da 0; REF que no existe da 2. La CI lo ejecuta
# contra origin/main desde validate-ci-local.sh --fresh-only.
#
# Salida: `fichero:línea:clase:texto` por hallazgo nuevo (texto = línea normalizada),
# `BASE: …` con los conocidos por clase y al final `ANALIZADOS: N ficheros`
# (invariante de conteo, L8). Entradas de la lista base que ya no casan: AVISO por
# stderr, no fallo. --emit-baseline imprime todos los hallazgos en formato de lista.
# Lista base: `clase<TAB>fichero<TAB>texto normalizado`, sin número de línea. Sin entradas
# muertas: un test exige 0 AVISO en el repo real (una entrada muerta es una exención viva
# que deja reintroducir un caso ya arreglado).
# Códigos: 0 sin hallazgos nuevos · 1 hallazgos nuevos · 2 error (fichero o lista
# ilegible, lista mal formada, cadena sin cerrar, ningún fichero que analizar).
#
# Fuera de alcance: sed/awk/jq y printf-JSON (lint-dato-en-filtro), execSync en TS,
# perl -e, node -e y ruby -e, y los ficheros fuera de las tres rutas (instaladores de
# la raíz, tests/). .opencode/hooks es un enlace a .claude/hooks: ya se analiza.
# Una opción con argumento solo cuenta si el argumento no parece un fichero: en
# `python3 -u tool.py -c "…"` el -c es de tool.py y no se marca.
# Fuera de alcance, revisión de seguridad de la PR #1715 (P2-2, P2-3); formas que hoy
# NO se detectan y quedan para una slice aparte (cada una exige su clase y su lista base):
#   - heredoc sin citar: `python3 - <<EOF` con `$x` dentro del cuerpo
#   - concatenación de comillas: `bash -c 'echo '"$x"`
#   - intérprete en una variable: `"$PY" -c "…$x…"`
#   - `-c` con el programa sin comillas: `bash -c $x`
# Sí se detectan los backticks y `sh -c -- "…"` (misma revisión, P2-3).
# Límites: análisis textual; un patrón dentro de comillas simples o de un heredoc
# también cuenta (falso positivo posible, se congela en la lista base).

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

exec python3 -I - "$SCRIPT_DIR" "$@" <<'PY'
import os, re, subprocess, sys
from collections import Counter

script_dir, args = sys.argv[1], sys.argv[2:]
root = os.path.dirname(script_dir)
baseline = os.path.join(script_dir, "lint-dato-en-programa.baseline")
use_baseline, emit, shrinks_ref = True, False, None

def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)

i = 0
while i < len(args):
    a = args[i]
    if a in ("--root", "--baseline", "--baseline-shrinks-from"):
        if i + 1 >= len(args):
            die(f"{a} necesita un valor")
        if a == "--root":
            root = args[i + 1]
        elif a == "--baseline":
            baseline = args[i + 1]
        else:
            shrinks_ref = args[i + 1]
        i += 2
        continue
    if a == "--no-baseline":
        use_baseline = False
    elif a == "--emit-baseline":
        emit, use_baseline = True, False
    elif a in ("-h", "--help"):
        print("uso: lint-dato-en-programa.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]"
              " | [--root DIR] [--baseline FILE] --baseline-shrinks-from REF")
        sys.exit(0)
    else:
        die(f"opción desconocida: {a}")
    i += 1

root = os.path.realpath(root)
if not os.path.isdir(root):
    die(f"--root no es un directorio: {root}")

def norm(s):
    return " ".join(s.split())

def parse_baseline(raw, src):
    out = Counter()
    for k, line in enumerate(raw, 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not all(parts):
            die(f"lista base mal formada en {src}, línea {k}: {line!r}")
        out[(parts[0], parts[1], norm(parts[2]))] += 1
    return out

def read_baseline():
    try:
        with open(baseline, encoding="utf-8") as fh:
            raw = fh.read().split("\n")
    except OSError as e:
        die(f"no se pudo leer la lista base {baseline}: {e.strerror}")
    return parse_baseline(raw, baseline)

if shrinks_ref is not None:
    # La lista base solo encoge: toda entrada que no estaba en REF es un caso tapado.
    def git(*a):
        return subprocess.run(["git", "-C", root, *a], capture_output=True)
    cur = read_baseline()
    top = git("rev-parse", "--show-toplevel")
    if top.returncode != 0:
        die(f"--baseline-shrinks-from necesita un repositorio git en {root}")
    rel = os.path.relpath(os.path.realpath(baseline),
                          os.path.realpath(top.stdout.decode().strip())).replace(os.sep, "/")
    if rel == ".." or rel.startswith("../"):
        die(f"la lista base {baseline} está fuera del repositorio")
    if git("rev-parse", "--verify", "--quiet", shrinks_ref + "^{commit}").returncode != 0:
        die(f"referencia desconocida: {shrinks_ref}")
    if git("cat-file", "-e", f"{shrinks_ref}:{rel}").returncode != 0:
        print(f"CRECE: 0 (la lista base no existe en {shrinks_ref})")
        sys.exit(0)
    old = git("show", f"{shrinks_ref}:{rel}")
    if old.returncode != 0:
        die(f"no se pudo leer {rel} en {shrinks_ref}")
    grown = cur - parse_baseline(old.stdout.decode("utf-8", "replace").split("\n"), f"{shrinks_ref}:{rel}")
    for (cls, f, txt), n in sorted(grown.items()):
        for _ in range(n):
            print(f"CRECE: {cls} {f} {txt}")
    print(f"CRECE: {sum(grown.values())} entradas nuevas respecto a {shrinks_ref}")
    sys.exit(1 if grown else 0)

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

PRE = r"(?:^|(?<=[\s;&|(`/{]))"
# opciones cortas o largas antes de -c; cada una puede llevar un argumento que no
# empieza por - ni por comilla y no tiene . ni / (`-W ignore`, `-X utf8`; no `tool.py`)
FLAGS = r"(?:\s+--?[A-Za-z][\w-]*(?:\s+(?![-\"'])[^\s\"';&|./]+)?)*\s+-[A-Za-z]*c(?:\s+--)?\s*\""
PROG = [("L2-python-c", re.compile(PRE + r"python[0-9.]*" + FLAGS)),
        ("L3-shell-c", re.compile(PRE + r"(?:ba|da|z|k)?sh" + FLAGS))]
# eval y source solo en posición de orden: «echo "no eval $x"» no es un eval
CMD = r"(?:^\s*|[;&|(`{]\s*|\b(?:then|do|else|if|elif|while|until|time|!)\s+)"
WRAP = r"(?:(?:command|builtin)\s+)?"
EVAL = re.compile(CMD + WRAP + r"eval\s+(\S.*)$")
SRC = re.compile(CMD + WRAP + r"(?:source|\.)\s+<\((.*)$")
INTERP = re.compile(r"(?<!\\)(?:\$[A-Za-z_{(0-9@*]|`)")

def scan(rel, text):
    lines = text.split("\n")
    starts = [0]
    for ln in lines:
        starts.append(starts[-1] + len(ln) + 1)
    def lineno(pos):
        lo, hi = 0, len(lines) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if starts[mid] <= pos:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1
    found = set()
    for cls, rx in PROG:
        for m in rx.finditer(text):
            ln = lineno(m.start())
            if lines[ln - 1].lstrip().startswith("#"):
                continue
            j, depth = m.end(), 0
            while True:
                if j >= len(text):
                    die(f"{rel}:{ln}: cadena de {cls} sin cerrar")
                c = text[j]
                if c == "\\":
                    j += 2
                    continue
                if c in "$`" and j + 1 < len(text) and INTERP.match(text, j):
                    found.add((lineno(j), cls))
                    if c == "$" and text[j + 1] == "(":
                        depth += 1
                        j += 2
                        continue
                elif c == "(" and depth:
                    depth += 1
                elif c == ")" and depth:
                    depth -= 1
                elif c == '"' and not depth:
                    break
                j += 1
    for n, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        for cls, rx in (("L3-eval", EVAL), ("L3-source", SRC)):
            m = rx.search(line)
            if m and INTERP.search(m.group(1)):
                found.add((n, cls))
    return [(rel, n, cls, norm(lines[n - 1])) for n, cls in sorted(found)]

findings, analyzed = [], 0
for rel, full in candidates():
    if not is_shell(rel, full):
        continue
    try:
        with open(full, "rb") as fh:
            text = fh.read().decode("utf-8", "replace")
    except OSError as e:
        die(f"no se pudo leer {rel}: {e.strerror}")
    analyzed += 1
    findings.extend(scan(rel, text))

if analyzed == 0:
    die(f"ningún fichero de shell que analizar en {root}")

if emit:
    for rel, n, cls, txt in sorted(findings, key=lambda f: (f[0], f[2], f[3])):
        print(f"{cls}\t{rel}\t{txt}")
    print(f"ANALIZADOS: {analyzed} ficheros", file=sys.stderr)
    sys.exit(0)

base = read_baseline() if use_baseline else Counter()

new, known = [], Counter()
for rel, n, cls, txt in findings:
    key = (cls, rel, txt)
    if base[key] > 0:
        base[key] -= 1
        known[cls] += 1
    else:
        new.append(f"{rel}:{n}:{cls}:{txt}")

for line in new:
    print(line)
for (cls, rel, txt), left in sorted(base.items()):
    for _ in range(left):
        print(f"AVISO: entrada de la lista base que ya no casa: {cls} {rel} {txt}", file=sys.stderr)
if use_baseline:
    detail = " ".join(f"{c}={known[c]}" for c in ("L2-python-c", "L3-shell-c", "L3-eval", "L3-source"))
    print(f"BASE: {sum(known.values())} conocidos ({detail})")
print(f"NUEVOS: {len(new)}")
print(f"ANALIZADOS: {analyzed} ficheros")
sys.exit(1 if new else 0)
PY
