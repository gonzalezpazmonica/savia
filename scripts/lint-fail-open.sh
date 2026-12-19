#!/usr/bin/env bash
# lint-fail-open.sh — un error o un valor inesperado nunca se lee como «pasa».
#
# Lección de seguridad L10, regla comprobable 1. Recorre scripts/, .claude/hooks/ y
# projects/*/scripts (shell: *.sh, *.bash o shebang de sh/bash/dash/zsh/ksh; Python:
# *.py o shebang de python) y marca:
#
#   FO1  (shell) `cmd || true` (o `|| :`) y, en esa línea tras el `||` o en las 5
#        siguientes, una lectura de `$?` o de una variable `rc`/`*_rc` (`$rc`, `${x_rc}`,
#        o sin `$` en aritmética: `(( rc ))`, `[[ rc -ne 0 ]]`; sin distinguir
#        mayúsculas). `|| x=$?` no cuenta como lectura. También se marca, sin leer
#        rc, `|| true` sobre una orden de comprobación: la primera palabra (tras
#        bash/timeout/env…, sin ruta ni .sh/.py) empieza por check, guard, gate,
#        validate, verify, lint, audit o scan (`check_config || true`).
#   FO2  (shell) defecto permisivo en jq: `// "ALLOW"`, `// "allow"`, `// "pass"` o
#        `// true` (allow/pass sin distinguir mayúsculas).
#   FO3  (shell) rama de `case` que junta ALLOW o PASS con el comodín: `ALLOW|*)`.
#   FO4  (fichero de gate: una palabra del nombre, separada por - _ o ., empieza por
#        guard, gate o check; «aggregate» no cuenta; Python o Python embebido
#        en shell) manejador `except …:` cuyo cuerpo es solo `pass` (la cabecera
#        puede partirse en varias líneas dentro de paréntesis, hasta 10).
#
# Forma correcta: `rc=0; cmd || rc=$?`; defecto DENY o sin defecto y validar el valor;
# `*)` que deniega; manejador que registra y sale con error.
#
# Uso: lint-fail-open.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]
#
# Salida: `fichero:línea:clase:texto` por hallazgo nuevo (texto = línea normalizada),
# `BASE: …` con los conocidos por clase, `OMITIDOS: N` (versionados en git pero
# ausentes del árbol), `NO_REGULARES: N` (enlaces simbólicos u otros no regulares, no se
# siguen: dan 2, fallo cerrado, porque dejan código sin analizar) y al final `ANALIZADOS: N ficheros` (invariante de conteo, L8).
# Un fichero listado que no se puede inspeccionar (p. ej. directorio sin permiso) da 2. Entradas de la lista base que ya no casan: AVISO por
# stderr, no fallo. --emit-baseline imprime todos los hallazgos en formato de lista.
# Lista base: `clase<TAB>fichero<TAB>texto normalizado`, sin número de línea.
# Códigos: 0 sin hallazgos nuevos · 1 hallazgos nuevos · 2 error (fichero o lista
# ilegible, lista mal formada, ningún fichero que analizar, ruta no regular en el alcance).
#
# Alcance y amenaza: accidental, no adversario. Análisis textual por líneas; un
# patrón dentro de una cadena o de un heredoc también cuenta (falso positivo
# posible, se congela en la lista base). FO1 no sigue el flujo: un `$rc` de otra
# orden a menos de 5 líneas cuenta.

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# -I: sin el cwd ni PYTHONPATH en sys.path; un subprocess.py ajeno no apaga el lint (r2 #1727).
exec python3 -I - "$SCRIPT_DIR" "$@" <<'PY'
import os, re, stat, subprocess, sys
from collections import Counter

CLASSES = ("FO1", "FO2", "FO3", "FO4")
script_dir, args = sys.argv[1], sys.argv[2:]
root = os.path.dirname(script_dir)
baseline = os.path.join(script_dir, "lint-fail-open.baseline")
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
        print("uso: lint-fail-open.sh [--root DIR] [--baseline FILE | --no-baseline] [--emit-baseline]")
        sys.exit(0)
    else:
        die(f"opción desconocida: {a}")
    i += 1

root = os.path.realpath(root)
if not os.path.isdir(root):
    die(f"--root no es un directorio: {root}")

def in_scope(rel):
    p = rel.split("/")
    # Se incluye el propio directorio raíz del alcance (`scripts`, `.claude/hooks`,
    # `projects/<p>/scripts`): si es un enlace simbólico no se recorre y debe contarse.
    return (p[0] == "scripts" or p[:2] == [".claude", "hooks"]
            or (p[0] == "projects" and len(p) > 2 and p[2] == "scripts"))

missing, nonreg = [], []
# core.fsmonitor=false: --root puede ser un repo ajeno y su config no debe ejecutar nada.
GIT = ["git", "-c", "core.fsmonitor=false", "-C"]

def candidates():
    top = subprocess.run(GIT + [root, "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True)
    if top.returncode == 0 and os.path.realpath(top.stdout.strip()) == root:
        ls = subprocess.run(GIT + [root, "ls-files", "-z", "-co", "--exclude-standard",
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
            # os.walk no entra en enlaces a directorio: se listan para contarlos en NO_REGULARES
            for f in files + [d for d in dirs if os.path.islink(os.path.join(dirpath, d))]:
                rels.append(os.path.relpath(os.path.join(dirpath, f), root).replace(os.sep, "/"))
    for rel in rels:
        if not in_scope(rel):
            continue
        full = os.path.join(root, rel)
        # lstat y no isfile: isfile se traga el error de permisos y el fichero
        # desaparecería del recuento sin aviso (L10, L8).
        try:
            st = os.lstat(full)
        except (FileNotFoundError, NotADirectoryError):
            missing.append(rel)  # versionado y borrado del árbol: se cuenta aparte
            continue
        except OSError as e:
            die(f"no se pudo inspeccionar {rel}: {e.strerror}")
        if stat.S_ISREG(st.st_mode):
            yield rel, full
        else:
            nonreg.append(rel)  # enlace u otro no regular: no se sigue, pero se cuenta (L8)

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

OR_TRUE = re.compile(r"\|\|\s*(?:true|:)(?=$|[\s;&|)}])")
OR_ASSIGN = re.compile(r"\|\|\s*[A-Za-z_]\w*=\$\?")
RC_READ = re.compile(r"\$\?|\$\{?(?:[A-Za-z0-9_]*_)?rc(?![A-Za-z0-9_])", re.I)
# lecturas sin `$` en contexto aritmético: `(( rc != 0 ))`, `(( gate_rc ))`, `[[ rc -ne 0 ]]`
_RC = r"(?<![\w$])(?:[A-Za-z0-9_]*_)?rc(?!\w)"
_CMP = r"-(?:eq|ne|lt|le|gt|ge)\b"
RC_ARITH = re.compile(r"\(\((?:(?!\)\)).)*?" + _RC + "|" + _RC + r"\s+" + _CMP + "|" + _CMP
                      + r"\s+" + _RC, re.I)
EXCEPT_START = re.compile(r"^\s*except\b")
JQ_DEFAULT = re.compile(r"(?<![:/])//\s*(?:\\?\"(?i:allow|pass|true)\\?\"|true\b)")
CASE_ARM = re.compile(r"(?:^|;;|\bin\b)\s*\(?\s*((?:[^|()\s;]+\s*\|\s*)+[^|()\s;]+)\s*\)")
EXCEPT = re.compile(r"^(\s*)except\b[^:]*:\s*(.*)$")
# guard/gate/check al principio de una palabra del nombre: «aggregate» no es un gate
GATE_NAME = re.compile(r"(?:^|[-_.])(?:guard|gate|check)", re.I)

# `|| true` sobre una orden cuyo propósito es comprobar (check_x, validate-y.sh, bash scripts/verify-z.sh):
# el fallo del check se traga aunque nadie lea `$?` después.
CHECK_WORD = re.compile(r"^(?:check|guard|gate|validate|verify|lint|audit|scan)(?![a-z])", re.I)
CMD_PREFIX = {"bash", "sh", "python3", "python", "source", ".", "exec", "timeout", "env", "sudo",
              "command", "time", "nohup"}
CMD_SPLIT = re.compile(r"&&|;|\|(?!\|)|\$\(|\(|`")

def check_command(left):
    for tok in CMD_SPLIT.split(left)[-1].split():
        tok = tok.strip("\"'(){}!")
        if (not tok or tok.startswith(("-", "$")) or tok in CMD_PREFIX
                or re.match(r"[A-Za-z_]\w*=", tok) or re.fullmatch(r"\d+[smhd]?", tok)):
            continue
        return bool(CHECK_WORD.match(re.sub(r"\.(sh|py|bash)$", "", tok.rsplit("/", 1)[-1])))
    return False

def norm(s):
    return " ".join(s.split())

def is_comment(line):
    return line.lstrip().startswith("#")

def strip_py_comment(s):
    return s.split("#", 1)[0].strip()

def indent(s):
    return len(s) - len(s.lstrip())

def scan(rel, text, k):
    lines = text.split("\n")
    found = set()
    if k == "sh":
        for n, line in enumerate(lines, 1):
            if is_comment(line):
                continue
            m = OR_TRUE.search(line)
            if m:
                window = [line[m.end():]] + [l for l in lines[n:n + 5] if not is_comment(l)]
                if any(RC_READ.search(w) or RC_ARITH.search(w)
                       for w in (OR_ASSIGN.sub("", x) for x in window)):
                    found.add((n, "FO1"))
                elif check_command(line[:m.start()]):
                    found.add((n, "FO1"))
            if JQ_DEFAULT.search(line):
                found.add((n, "FO2"))
            for cm in CASE_ARM.finditer(line):
                toks = [t.strip().strip("\"'") for t in cm.group(1).split("|")]
                if "*" in toks and any(t.upper() in ("ALLOW", "PASS") for t in toks):
                    found.add((n, "FO3"))
    if GATE_NAME.search(os.path.basename(rel)):
        for n, line in enumerate(lines, 1):
            m, end = EXCEPT.match(line), n
            if not m and EXCEPT_START.match(line):
                # cabecera partida: `except (A,\n    B):` — unir hasta cerrar paréntesis y `:`
                joined = strip_py_comment(line)
                for j in range(n, min(n + 10, len(lines))):
                    joined += " " + strip_py_comment(lines[j])
                    if joined.count("(") <= joined.count(")"):
                        m, end = EXCEPT.match(line[:indent(line)] + joined.lstrip()), j + 1
                        break
            if not m:
                continue
            rest = strip_py_comment(m.group(2))
            if rest:
                if rest == "pass":
                    found.add((n, "FO4"))
                continue
            base, body = len(m.group(1)), []
            for nxt in lines[end:]:
                s = strip_py_comment(nxt)
                if not s:
                    continue
                if indent(nxt) <= base:
                    break
                body.append(s)
                if len(body) > 1:
                    break
            if body == ["pass"]:
                found.add((n, "FO4"))
    return [(rel, n, cls, norm(lines[n - 1])) for n, cls in sorted(found)]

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
    findings.extend(scan(rel, text, k))

if analyzed == 0:
    die(f"ningún fichero de shell ni de Python que analizar en {root}")

def fail_nonreg():
    # Fail-closed (L10): lo que no se puede inspeccionar no es «limpio». Un enlace
    # simbólico en el alcance dejaría código ejecutable sin analizar con PASS.
    if nonreg:
        for rel in sorted(nonreg):
            print(f"NO_REGULAR: {rel}", file=sys.stderr)
        print(f"ERROR: {len(nonreg)} ruta(s) en el alcance sin analizar (enlaces simbólicos u otros no regulares)", file=sys.stderr)
        return True
    return False

if emit:
    for rel, n, cls, txt in sorted(findings, key=lambda f: (f[0], f[2], f[3])):
        print(f"{cls}\t{rel}\t{txt}")
    print(f"OMITIDOS: {len(missing)} versionados ausentes del arbol", file=sys.stderr)
    print(f"NO_REGULARES: {len(nonreg)} sin analizar (enlaces simbolicos u otros no regulares)", file=sys.stderr)
    print(f"ANALIZADOS: {analyzed} ficheros", file=sys.stderr)
    sys.exit(2 if fail_nonreg() else 0)

base = Counter()
if use_baseline:
    try:
        with open(baseline, encoding="utf-8") as fh:
            raw = fh.read().split("\n")
    except (OSError, UnicodeDecodeError) as e:
        die(f"no se pudo leer la lista base {baseline}: {e}")
    for k, line in enumerate(raw, 1):
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3 or not all(parts) or parts[0] not in CLASSES:
            die(f"lista base mal formada en la línea {k}: {line!r}")
        base[(parts[0], parts[1], norm(parts[2]))] += 1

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
    detail = " ".join(f"{c}={known[c]}" for c in CLASSES)
    print(f"BASE: {sum(known.values())} conocidos ({detail})")
print(f"NUEVOS: {len(new)}")
print(f"OMITIDOS: {len(missing)} versionados ausentes del arbol")
print(f"NO_REGULARES: {len(nonreg)} sin analizar (enlaces simbolicos u otros no regulares)")
print(f"ANALIZADOS: {analyzed} ficheros")
if fail_nonreg():
    sys.exit(2)
sys.exit(1 if new else 0)
PY
