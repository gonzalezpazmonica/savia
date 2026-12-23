#!/usr/bin/env bash
# lint-execsync-cadena.sh — Lección L3 (texto externo que acaba como programa
# de shell), parte TS/JS. La parte de shell (bash -c, eval, source) la cubre
# otro lint.
#
# Prohibido pasar a una shell una orden construida con datos. Lista cada:
#   - execSync( / exec( / execAsync( (también child_process.X, cp.X),
#   - spawn( / spawnSync( / execFile( / execFileSync( con `shell: true` (o
#     `shell: "<shell>"`),
# cuyo primer argumento no es un literal: plantilla con ${..}, concatenación
# con alguna parte no literal, o una variable o llamada. `regex.exec(` y
# `function spawn(` no cuentan. También cuentan los alias de child_process del
# propio fichero: `import * as X` / `import X` / `const X = require(..)` /
# `await import(..)` (X.exec), `{ execSync as sh }` / `{ exec: run }` (sh(,
# run() y `const r = promisify(exec)` (r(). La forma correcta es
# `execFileSync(bin, [args])` o `spawn(bin, [args])` sin shell.
#
# Alcance: .opencode/, scripts/opencode-plugin/, projects/*/src (ficheros .ts
# .tsx .js .jsx .mjs .cjs .mts .cts; excluye node_modules, dist, __tests__, test, tests y
# *.test.* / *.spec.*). Con .git en la raíz usa los ficheros que git conoce
# (versionados y nuevos no ignorados); sin .git recorre el árbol.
#
# Lista base congelada: tests/baselines/lint-execsync-cadena.tsv, una línea
# por caso «fichero<TAB>texto normalizado» (espacios colapsados). Los casos
# en la lista base no fallan; una entrada que ya no casa da AVISO (bórrala).
#
# Uso:  bash scripts/lint-execsync-cadena.sh [--root DIR] [--baseline FILE]
#       bash scripts/lint-execsync-cadena.sh --print-baseline   (regenerar)
# Salida: fichero:línea:texto por hallazgo nuevo; «ficheros analizados: N».
# Exit: 0 limpio · 1 hallazgos nuevos · 2 no pudo leer (raíz o fichero).
set -uo pipefail

ROOT="${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
BASELINE=""
PRINT_BASELINE=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    --baseline) BASELINE="${2:-}"; shift 2 ;;
    --print-baseline) PRINT_BASELINE=true; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "lint-execsync-cadena: argumento desconocido: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$ROOT" || ! -d "$ROOT" ]]; then
  echo "lint-execsync-cadena: no puedo leer la raíz: ${ROOT:-<vacía>}" >&2
  exit 2
fi
[[ -n "$BASELINE" ]] || BASELINE="$ROOT/tests/baselines/lint-execsync-cadena.tsv"

ROOT="$ROOT" BASELINE="$BASELINE" PRINT_BASELINE="$PRINT_BASELINE" python3 -I - <<'PY'
import os, re, subprocess, sys
from collections import Counter

root = os.path.realpath(os.environ["ROOT"])
baseline_path = os.environ["BASELINE"]
print_baseline = os.environ["PRINT_BASELINE"] == "true"

EXTS = (".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs", ".mts", ".cts")
SKIP_DIRS = {"node_modules", "dist", "test", "tests", "__tests__"}
TEST_FILE = re.compile(r"\.(test|spec)\.[cm]?[jt]sx?$")
# Nombres de módulo con los que se suele importar child_process.
CP_RECEIVERS = {"child_process", "childProcess", "cp"}
EXEC_FNS = {"execSync", "exec", "execAsync"}
# Solo con shell: true (o shell: "<shell>").
SPAWN_FNS = {"spawn", "spawnSync", "execFile", "execFileSync"}
# execSync/execAsync/spawnSync/execFileSync son nombres propios: cuentan con
# cualquier receptor. exec/spawn/execFile con receptor solo si es child_process
# (regex.exec no).
UNIQUE_FNS = {"execSync", "execAsync", "spawnSync", "execFileSync"}
BASE_FNS = EXEC_FNS | SPAWN_FNS
SHELL_OPT = re.compile(r"\bshell\s*:\s*(?:true\b|['\"`])")

IDENT = r"[A-Za-z_$][\w$]*"
CP_MOD = r"""['"`](?:node:)?child_process['"`]"""
CP_SRC = r"(?:require|(?:await\s+)?import)\s*\(\s*" + CP_MOD + r"\s*\)"
NS_IMPORTS = [
    re.compile(rf"\bimport\s+\*\s+as\s+({IDENT})\s+from\s*{CP_MOD}"),
    re.compile(rf"\bimport\s+({IDENT})\s*(?:,\s*\{{[^}}]*\}}\s*)?from\s*{CP_MOD}"),
    re.compile(rf"\b(?:const|let|var)\s+({IDENT})\s*=\s*{CP_SRC}"),
]
NAMED_IMPORTS = [
    re.compile(rf"\bimport\s+(?:{IDENT}\s*,\s*)?\{{([^}}]*)\}}\s*from\s*{CP_MOD}"),
    re.compile(rf"\b(?:const|let|var)\s*\{{([^}}]*)\}}\s*=\s*{CP_SRC}"),
]
PROMISIFY = re.compile(
    rf"\b(?:const|let|var)\s+({IDENT})\s*=\s*(?:{IDENT}\s*\.\s*)?promisify\s*\(\s*"
    rf"(?:({IDENT})\s*\.\s*)?({IDENT})\s*\)")


def cp_aliases(code):
    """Alias de child_process en el fichero: (receptores, {nombre: función})."""
    recvs, fns = set(CP_RECEIVERS), {}
    for rx in NS_IMPORTS:
        recvs.update(m.group(1) for m in rx.finditer(code))
    for rx in NAMED_IMPORTS:
        for m in rx.finditer(code):
            for item in m.group(1).split(","):
                item = re.sub(r"=.*$", "", item, flags=re.S).strip()
                item = re.sub(r"^type\s+", "", item)
                pair = re.split(r"\s+as\s+|\s*:\s*", item)
                if len(pair) == 2 and pair[0] in BASE_FNS and re.fullmatch(IDENT, pair[1]):
                    if pair[1] != pair[0]:
                        fns[pair[1]] = pair[0]
    for m in PROMISIFY.finditer(code):
        recv, target = m.group(2), m.group(3)
        canon = fns.get(target, target) if recv is None else target
        if canon in EXEC_FNS and (recv is None or recv in recvs):
            fns[m.group(1)] = "execAsync"
    return recvs, fns


def call_regex(names):
    alt = "|".join(re.escape(n) for n in sorted(names, key=len, reverse=True))
    return re.compile(rf"(?<![\w$])({alt})\s*(?:\?\.\s*)?\(")


def in_scope(rel):
    parts = rel.split("/")
    if not rel.endswith(EXTS) or TEST_FILE.search(rel):
        return False
    if any(p in SKIP_DIRS for p in parts[:-1]):
        return False
    if rel.startswith(".opencode/") or rel.startswith("scripts/opencode-plugin/"):
        return True
    return len(parts) >= 4 and parts[0] == "projects" and parts[2] == "src"


def list_files():
    if os.path.exists(os.path.join(root, ".git")):
        try:
            out = subprocess.run(
                ["git", "-C", root, "ls-files", "-z", "--cached", "--others",
                 "--exclude-standard", "--", ".opencode",
                 "scripts/opencode-plugin", "projects"],
                capture_output=True, check=True).stdout
            rels = [p.decode("utf-8", "replace") for p in out.split(b"\0") if p]
            return sorted({r for r in rels if in_scope(r)
                           and os.path.isfile(os.path.join(root, r))})
        except (OSError, subprocess.CalledProcessError):
            pass
    rels = []
    for base in (".opencode", "scripts/opencode-plugin", "projects"):
        top = os.path.join(root, base)
        for dp, dns, fns in os.walk(top):
            dns[:] = [d for d in dns if d not in SKIP_DIRS]
            for fn in fns:
                rel = os.path.relpath(os.path.join(dp, fn), root).replace(os.sep, "/")
                if in_scope(rel):
                    rels.append(rel)
    return sorted(rels)


def skip_string(src, i):
    """Devuelve el índice tras el literal que empieza en src[i]."""
    q, j, n = src[i], i + 1, len(src)
    while j < n:
        c = src[j]
        if c == "\\":
            j += 2
            continue
        if c == q:
            return j + 1
        if q == "`" and src.startswith("${", j):
            j = skip_braces(src, j + 1)
            continue
        if q != "`" and c == "\n":
            return j
        j += 1
    return n


def skip_braces(src, i):
    """src[i] == '{'; devuelve el índice tras la llave de cierre."""
    depth, j, n = 0, i, len(src)
    while j < n:
        c = src[j]
        if c in "'\"`":
            j = skip_string(src, j)
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return n


def strip_comments(src):
    """Sustituye comentarios por espacios (conserva saltos de línea y offsets)."""
    out, i, n = list(src), 0, len(src)
    while i < n:
        c = src[i]
        if c in "'\"`":
            i = skip_string(src, i)
            continue
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if out[k] != "\n":
                    out[k] = " "
            i = j
            continue
        if c == "/" and regex_context(out, i):
            j = regex_end(src, i)
            if j is not None:
                # Cuerpo de la regex en blanco: sus comillas no abren cadenas.
                for k in range(i + 1, j - 1):
                    out[k] = " "
                i = j
                continue
        i += 1
    return "".join(out)


REGEX_PREV_WORDS = {"return", "typeof", "case", "do", "else", "in", "of", "new",
                    "delete", "void", "throw", "yield", "await", "instanceof"}


def regex_context(out, i):
    """¿Un '/' en out[i] abre una regex (y no es una división)?"""
    k = i - 1
    while k >= 0 and out[k] in " \t\r\n":
        k -= 1
    if k < 0:
        return True
    c = out[k]
    # x++ / 2 y y-- / 2: postfijo, la '/' divide (++/re/ no es JS válido).
    if c in "+-" and k > 0 and out[k - 1] == c:
        return False
    # '</' pegado: cierre de etiqueta JSX (</td>), no una regex.
    if c == "<" and k == i - 1:
        return False
    # '>' que cierra una etiqueta JSX (<td>/..., <a href={u}>/...): texto, no
    # regex. Etiqueta = el último '<' de la línea va seguido de letra, '/' o
    # '>'. No aplica a '=>' (flecha) ni a 'n > /re/' sin etiqueta en la línea.
    if c == ">" and not (k > 0 and out[k - 1] == "="):
        start = k
        while start > 0 and out[start - 1] != "\n":
            start -= 1
        lt = "".join(out[start:k]).rfind("<")
        if lt >= 0:
            nxt = out[start + lt + 1]
            if nxt.isalpha() or nxt in "/>":
                return False
    if c in "(,=:[!&|?{};+-*%<>~^":
        return True
    if c.isalnum() or c in "_$":
        end = k + 1
        while k >= 0 and (out[k].isalnum() or out[k] in "_$"):
            k -= 1
        return "".join(out[k + 1:end]) in REGEX_PREV_WORDS
    return False


def regex_end(src, i):
    """src[i] == '/' que abre regex: índice tras la '/' de cierre, o None si
    la línea acaba antes (entonces no era una regex)."""
    j, n, in_class = i + 1, len(src), False
    while j < n:
        c = src[j]
        if c == "\n":
            return None
        if c == "\\":
            j += 2
            continue
        if c == "[":
            in_class = True
        elif c == "]":
            in_class = False
        elif c == "/" and not in_class:
            return j + 1
        j += 1
    return None


def call_args(src, i):
    """i apunta tras '('. Devuelve (primer argumento, resto hasta ')')."""
    depth, j, n, first_end = 0, i, len(src), None
    while j < n:
        c = src[j]
        if c in "'\"`":
            j = skip_string(src, j)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                break
            depth -= 1
        elif c == "," and depth == 0 and first_end is None:
            first_end = j
        j += 1
    if first_end is None:
        return src[i:j], ""
    return src[i:first_end], src[first_end + 1:j]


def split_top(expr, sep="+"):
    parts, depth, j, start, n = [], 0, 0, 0, len(expr)
    while j < n:
        c = expr[j]
        if c in "'\"`":
            j = skip_string(expr, j)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == sep and depth == 0:
            parts.append(expr[start:j])
            start = j + 1
        j += 1
    parts.append(expr[start:])
    return [p.strip() for p in parts]


def closes_at_end(e, k):
    depth, j, n = 0, k, len(e)
    while j < n:
        c = e[j]
        if c in "'\"`":
            j = skip_string(e, j)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return e[j + 1:].strip() == ""
        j += 1
    return False


def template_has_interp(body):
    j, n = 0, len(body)
    while j < n:
        if body[j] == "\\":
            j += 2
            continue
        if body.startswith("${", j):
            return True
        j += 1
    return False


def part_literal(p):
    p = p.strip()
    while p.startswith("(") and closes_at_end(p, 0):
        p = p[1:-1].strip()
    if not p:
        return False
    if p[0] in "'\"" and skip_string(p, 0) == len(p):
        return True
    if p[0] == "`" and skip_string(p, 0) == len(p):
        return not template_has_interp(p[1:-1])
    return False


def arg_literal(arg):
    return all(part_literal(p) for p in split_top(arg))


def receiver(code, start):
    """Nombre antes de '.' inmediatamente previo a start, o None si no hay '.'."""
    k = start - 1
    while k >= 0 and code[k] in " \t":
        k -= 1
    if k < 0 or code[k] != ".":
        return None
    k -= 1
    while k >= 0 and code[k] in " \t":
        k -= 1
    end = k + 1
    while k >= 0 and (code[k].isalnum() or code[k] in "_$"):
        k -= 1
    return code[k + 1:end]


def is_declaration(code, start):
    before = code[max(0, start - 40):start]
    return re.search(r"\bfunction\s*\*?\s*$", before) is not None


def mask_strings(code):
    """Blanquea el texto de los literales (conserva el código de ${..}), para
    que un `exec(` escrito dentro de una cadena no cuente como llamada."""
    out, i, n = list(code), 0, len(code)

    def blank(a, b):
        for k in range(a, b):
            if out[k] != "\n":
                out[k] = " "

    while i < n:
        c = code[i]
        if c in "'\"":
            j = skip_string(code, i)
            blank(i + 1, max(i + 1, j - 1))
            i = j
            continue
        if c == "`":
            j = i + 1
            while j < n and code[j] != "`":
                if code[j] == "\\":
                    blank(j, min(n, j + 2))
                    j += 2
                    continue
                if code.startswith("${", j):
                    j = skip_braces(code, j + 1)
                    continue
                blank(j, j + 1)
                j += 1
            i = j + 1
            continue
        i += 1
    return "".join(out)


def norm(text):
    return re.sub(r"\s+", " ", text).strip()


files = list_files()
unreadable, findings = [], []
for rel in files:
    try:
        with open(os.path.join(root, rel), encoding="utf-8", errors="replace") as fh:
            src = fh.read()
    except OSError as exc:
        unreadable.append(f"{rel}: {exc.strerror}")
        continue
    code = strip_comments(src)
    lines = src.split("\n")
    recvs, aliases = cp_aliases(code)
    for m in call_regex(BASE_FNS | set(aliases)).finditer(mask_strings(code)):
        name = m.group(1)
        recv = receiver(code, m.start())
        if name in aliases and name not in BASE_FNS:
            if recv is not None:
                continue
            fn = aliases[name]
        else:
            fn = name
            if recv is not None and fn not in UNIQUE_FNS and recv not in recvs:
                continue
        if is_declaration(code, m.start()):
            continue
        first, rest = call_args(code, m.end())
        if fn in SPAWN_FNS and not SHELL_OPT.search(rest):
            continue
        if arg_literal(first):
            continue
        lineno = code.count("\n", 0, m.start()) + 1
        findings.append((rel, lineno, norm(lines[lineno - 1])))

if unreadable:
    for u in unreadable:
        print(f"lint-execsync-cadena: no puedo leer {u}", file=sys.stderr)
    print(f"ficheros analizados: {len(files) - len(unreadable)} (sin leer: {len(unreadable)})")
    sys.exit(2)

if print_baseline:
    print("# lint-execsync-cadena: lista base congelada (L3, TS/JS). fichero<TAB>texto normalizado")
    for rel, _, text in findings:
        print(f"{rel}\t{text}")
    sys.exit(0)

base = Counter()
if os.path.isfile(baseline_path):
    try:
        with open(baseline_path, encoding="utf-8") as fh:
            for line in fh:
                line = line.rstrip("\n")
                if not line.strip() or line.startswith("#") or "\t" not in line:
                    continue
                f, t = line.split("\t", 1)
                base[(f, norm(t))] += 1
    except OSError as exc:
        print(f"lint-execsync-cadena: no puedo leer la lista base: {exc.strerror}", file=sys.stderr)
        sys.exit(2)

remaining = Counter(base)
new = []
for rel, lineno, text in findings:
    key = (rel, text)
    if remaining[key] > 0:
        remaining[key] -= 1
    else:
        new.append((rel, lineno, text))

for (f, t), c in sorted(remaining.items()):
    for _ in range(c):
        print(f"AVISO: entrada de la lista base que ya no casa (bórrala): {f}\t{t}")

for rel, lineno, text in new:
    print(f"{rel}:{lineno}:{text}")

known = len(findings) - len(new)
print(f"ficheros analizados: {len(files)} · órdenes de shell con cadena: {len(findings)} "
      f"(en lista base: {known}, nuevos: {len(new)})")
if new:
    print("FAIL: execSync/exec/spawn con shell y orden construida con datos (L3). "
          "Usa execFileSync(bin, [args]) o spawn(bin, [args]) sin shell.")
    sys.exit(1)
sys.exit(0)
PY
