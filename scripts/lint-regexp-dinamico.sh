#!/usr/bin/env bash
# lint-regexp-dinamico.sh — Lección L12 (ReDoS y coste superlineal en guards).
#
# Prohibido `new RegExp(` / `RegExp(` (también `globalThis.RegExp(`,
# `window.RegExp(`…) con entrada no escapada. Lista cada
# llamada cuyo primer argumento no es:
#   - un literal de cadena ('..', "..", `..` sin ${}, String.raw`..` sin ${}),
#   - un literal regex (/../),
#   - una llamada a una función de escape reconocida (ESCAPE_FNS),
#   - una concatenación (+) o plantilla cuyas partes no literales son todas
#     llamadas a una función de escape reconocida.
#
# Alcance: .opencode/plugins/, scripts/opencode-plugin/, projects/*/src
# (ficheros .ts .tsx .js .jsx .mjs .cjs; excluye node_modules, dist, tests y
# *.test.* / *.spec.*). Con .git en la raíz usa los ficheros que git conoce
# (versionados y nuevos no ignorados); sin .git recorre el árbol.
#
# Lista base congelada: tests/baselines/lint-regexp-dinamico.tsv, una línea
# por caso «fichero<TAB>texto normalizado» (espacios colapsados). Los casos
# en la lista base no fallan; una entrada que ya no casa da AVISO (bórrala).
#
# Uso:  bash scripts/lint-regexp-dinamico.sh [--root DIR] [--baseline FILE]
#       bash scripts/lint-regexp-dinamico.sh --print-baseline   (regenerar)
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
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "lint-regexp-dinamico: argumento desconocido: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$ROOT" || ! -d "$ROOT" ]]; then
  echo "lint-regexp-dinamico: no puedo leer la raíz: ${ROOT:-<vacía>}" >&2
  exit 2
fi
[[ -n "$BASELINE" ]] || BASELINE="$ROOT/tests/baselines/lint-regexp-dinamico.tsv"

ROOT="$ROOT" BASELINE="$BASELINE" PRINT_BASELINE="$PRINT_BASELINE" python3 -I - <<'PY'
import os, re, subprocess, sys
from collections import Counter

root = os.path.realpath(os.environ["ROOT"])
baseline_path = os.environ["BASELINE"]
print_baseline = os.environ["PRINT_BASELINE"] == "true"

ESCAPE_FNS = {"escapeRegExp", "escapeRegex", "escapeRegexp", "escapeRE",
              "regexEscape", "escapeStringRegexp", "_.escapeRegExp"}
EXTS = (".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs")
SKIP_DIRS = {"node_modules", "dist", "test", "tests", "__tests__"}
TEST_FILE = re.compile(r"\.(test|spec)\.[cm]?[jt]sx?$")
# globalThis./window./self./global. delante de RegExp es el mismo constructor.
CALL = re.compile(r"(?<![\w$.])(?:new\s+)?(?:(?:globalThis|window|self|global)\s*\??\.\s*)?RegExp\s*(?:\?\.\s*)?\(")


def in_scope(rel):
    parts = rel.split("/")
    if not rel.endswith(EXTS) or TEST_FILE.search(rel):
        return False
    if any(p in SKIP_DIRS for p in parts[:-1]):
        return False
    if rel.startswith(".opencode/plugins/") or rel.startswith("scripts/opencode-plugin/"):
        return True
    return len(parts) >= 4 and parts[0] == "projects" and parts[2] == "src"


def list_files():
    if os.path.exists(os.path.join(root, ".git")):
        try:
            out = subprocess.run(
                ["git", "-C", root, "ls-files", "-z", "--cached", "--others",
                 "--exclude-standard", "--", ".opencode/plugins",
                 "scripts/opencode-plugin", "projects"],
                capture_output=True, check=True).stdout
            rels = [p.decode("utf-8", "replace") for p in out.split(b"\0") if p]
            return sorted({r for r in rels if in_scope(r)
                           and os.path.isfile(os.path.join(root, r))})
        except (OSError, subprocess.CalledProcessError):
            pass
    rels = []
    for base in (".opencode/plugins", "scripts/opencode-plugin", "projects"):
        top = os.path.join(root, base)
        for dp, dns, fns in os.walk(top):
            dns[:] = [d for d in dns if d not in SKIP_DIRS]
            for fn in fns:
                rel = os.path.relpath(os.path.join(dp, fn), root).replace(os.sep, "/")
                if in_scope(rel):
                    rels.append(rel)
    return sorted(rels)


def strip_comments(src):
    """Sustituye comentarios por espacios (conserva saltos de línea y offsets)."""
    out, i, n = list(src), 0, len(src)
    while i < n:
        c = src[i]
        if c in "'\"`":
            j = skip_string(src, i)
            i = j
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
        i += 1
    return "".join(out)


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


def first_arg(src, i):
    """i apunta tras '('. Devuelve el texto del primer argumento."""
    depth, j, n = 0, i, len(src)
    while j < n:
        c = src[j]
        if c in "'\"`":
            j = skip_string(src, j)
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            if depth == 0:
                return src[i:j]
            depth -= 1
        elif c == "," and depth == 0:
            return src[i:j]
        j += 1
    return src[i:]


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


def is_escape_call(e):
    m = re.match(r"^([\w$.]+)\s*\(", e)
    if not m or m.group(1) not in ESCAPE_FNS:
        return False
    k = e.index("(")
    return first_arg(e, k + 1) is not None and closes_at_end(e, k)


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


def template_safe(body):
    """body: contenido entre backticks. Seguro si cada ${..} es escape."""
    j, n = 0, len(body)
    while j < n:
        if body[j] == "\\":
            j += 2
            continue
        if body.startswith("${", j):
            end = skip_braces(body, j + 1)
            if not is_escape_call(body[j + 2:end - 1].strip()):
                return False
            j = end
            continue
        j += 1
    return True


def part_safe(p):
    p = p.strip()
    while p.startswith("(") and closes_at_end(p, 0):
        p = p[1:-1].strip()
    if not p:
        return False
    if p[0] in "'\"" and skip_string(p, 0) == len(p):
        return True
    m = re.match(r"^(?:String\.raw\s*)?`", p)
    if m and skip_string(p, m.end() - 1) == len(p):
        return template_safe(p[m.end():-1])
    if re.match(r"^/(?![/*])(?:\\.|\[(?:\\.|[^\]\\])*\]|[^/\\\n])+/[a-z]*$", p):
        return True
    return is_escape_call(p)


def arg_safe(arg):
    parts = split_top(arg)
    return all(part_safe(p) for p in parts)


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
    for m in CALL.finditer(code):
        if arg_safe(first_arg(code, m.end())):
            continue
        lineno = code.count("\n", 0, m.start()) + 1
        findings.append((rel, lineno, norm(lines[lineno - 1])))

if unreadable:
    for u in unreadable:
        print(f"lint-regexp-dinamico: no puedo leer {u}", file=sys.stderr)
    print(f"ficheros analizados: {len(files) - len(unreadable)} (sin leer: {len(unreadable)})")
    sys.exit(2)

if print_baseline:
    print("# lint-regexp-dinamico: lista base congelada (L12). fichero<TAB>texto normalizado")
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
        print(f"lint-regexp-dinamico: no puedo leer la lista base: {exc.strerror}", file=sys.stderr)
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
print(f"ficheros analizados: {len(files)} · RegExp dinámicos: {len(findings)} "
      f"(en lista base: {known}, nuevos: {len(new)})")
if new:
    print("FAIL: RegExp con entrada no escapada (L12). Escapa con escapeRegExp/escapeRegex "
          "o usa un literal.")
    sys.exit(1)
sys.exit(0)
PY
