#!/usr/bin/env python3
"""L14: busca fusiones de PR en código ejecutable fuera de las ubicaciones permitidas.

Lo usa tests/test-lint-fusion-solo-con-grant.bats, que es donde vive la lista permitida congelada.

Detecta, en la parte de código de cada línea (sin comentarios):
  - `pr merge` como palabras sueltas (gh pr merge, command/env gh pr merge, "$GH" pr merge) y la forma
    de lista ["gh", "pr", "merge"];
  - `pulls/<n>/merge` (REST, p. ej. gh api -X PUT repos/o/r/pulls/1/merge);
  - las mutaciones GraphQL mergePullRequest y enqueuePullRequest;
  - `git [-C dir] push … main` con main como destino (main, HEAD:main, +main, refs/heads/main).

Une antes las líneas cuyo código acaba en `\\` (acento grave en PowerShell); un `\\` en un comentario no une.

Permitidos:
  --allow-file RUTA          el fichero entero.
  --allow-grant-block RUTA   solo dentro del bloque de nivel superior `if $MERGE; then … fi` y después de
                             una comprobación de la guarda `grant_ok` (`grant_ok ||` o `if ! grant_ok`).

Salida: una línea por aparición (hallazgo:/permitido:) y «ficheros analizados: N».
Código: 0 sin hallazgos, 1 con hallazgos, 2 error de uso.
"""
import argparse
import os
import re
import sys

ROOTS_FIXED = ("scripts", ".claude/hooks", ".opencode/plugins", "scripts/opencode-plugin")
ROOTS_PROJECT = ("scripts", "src")
SKIP_DIRS = {"node_modules", ".git", "dist", "build", "target", "coverage", "vendor", "__pycache__",
             "__tests__", "tests", "test", ".venv", "venv"}
CODE_EXT = {".sh", ".bash", ".py", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".cjs",
            ".ps1", ".psm1", ".vue", ".go", ".cs"}
HASH_EXT = {".sh", ".bash", ".py", ".ps1", ".psm1"}
PS_EXT = {".ps1", ".psm1"}  # en PowerShell el acento grave es escape y continuación, no comilla
TEST_NAME = re.compile(r"(^test[-_]|[-_.]tests?\.[^.]+$|\.(test|spec)\.[^.]+$|\.bats$)")

PATTERNS = (
    ("gh pr merge", re.compile(r"(?<![\w-])pr\s+merge(?![\w-])")),
    ("gh pr merge (lista)", re.compile(r"""["']pr["']\s*,\s*["']merge["']""")),
    ("pulls/<n>/merge", re.compile(r"pulls/[^/\s]+/merge(?![\w-])")),
    ("GraphQL merge", re.compile(r"\b(mergePullRequest|enqueuePullRequest)\b")),
)
GIT_PUSH = re.compile(r"\bgit\b(?:\s+-C\s+\S+|\s+-c\s+\S+|\s+--?[\w-]+(?:=\S+)?)*\s+push\b([^;|&\n]*)")
MAIN_REF = re.compile(r"^\+?(?:[^:\s]*:)?(?:refs/heads/)?main$")
MERGE_BLOCK_OPEN = re.compile(r"^if\s+\$MERGE\s*;\s*then\s*$")
GRANT_CHECK = re.compile(r"(?:\bgrant_ok\s*\|\||\bif\s+!\s+grant_ok\b)")


def code_part(line, ext, state):
    """Devuelve la parte de código de la línea. state['block'] marca un /* … */ abierto (TS/JS)."""
    out, i, quote, n = [], 0, None, len(line)
    hash_lang = ext in HASH_EXT or ext == ""
    quotes = "\"'" if ext in PS_EXT else "\"'`"
    while i < n:
        c = line[i]
        if state.get("block"):
            if line.startswith("*/", i):
                state["block"] = False
                i += 2
            else:
                i += 1
            continue
        if quote:
            out.append(c)
            if c in ("`" if ext in PS_EXT else "\\") and quote != "'" and i + 1 < n:
                out.append(line[i + 1])
                i += 2
                continue
            if c == quote:
                quote = None
            i += 1
            continue
        if c in quotes:
            quote = c
            out.append(c)
        elif hash_lang and c == "#" and (i == 0 or line[i - 1] in " \t;"):
            break
        elif not hash_lang and line.startswith("//", i):
            break
        elif not hash_lang and line.startswith("/*", i):
            state["block"] = True
            i += 2
            continue
        else:
            out.append(c)
        i += 1
    code = "".join(out)
    if not hash_lang and code.lstrip().startswith("*"):
        return ""  # continuación de un bloque /** … */ con el cierre en otra línea ya tratado
    return code


def logical_lines(lines, ext, state):
    """Une las líneas cuyo código acaba en continuación (barra invertida; acento grave en PowerShell).

    Solo mira la parte de código: una barra invertida al final de un comentario no continúa nada.
    Devuelve (número de la primera línea, línea física de apertura, código unido).
    """
    cont = "`" if ext in PS_EXT else "\\"
    i, n = 0, len(lines)
    while i < n:
        start, first = i + 1, lines[i]
        parts = []
        while True:
            code = code_part(lines[i], ext, state)
            body = code.rstrip()
            # Un número par de caracteres de escape al final son escapes literales (`\\`), no continuación.
            trailing = len(body) - len(body.rstrip(cont))
            if trailing % 2 == 1 and i + 1 < n:
                parts.append(body[:-1])
                i += 1
                continue
            parts.append(code)
            break
        i += 1
        yield start, first, " ".join(parts)


def hits(code):
    found = [name for name, rx in PATTERNS if rx.search(code)]
    for m in GIT_PUSH.finditer(code):
        for tok in m.group(1).split():
            if MAIN_REF.match(tok.strip("\"'`),[]")):
                found.append("git push a main")
                break
    return found


def candidates(root):
    roots = [os.path.join(root, r) for r in ROOTS_FIXED]
    pdir = os.path.join(root, "projects")
    if os.path.isdir(pdir):
        for p in sorted(os.listdir(pdir)):
            roots += [os.path.join(pdir, p, r) for r in ROOTS_PROJECT]
    seen = set()
    for r in roots:
        if not os.path.isdir(r):
            continue
        for d, dirs, files in os.walk(r):
            dirs[:] = sorted(x for x in dirs if x not in SKIP_DIRS)
            for f in sorted(files):
                path = os.path.join(d, f)
                real = os.path.realpath(path)
                if real in seen or TEST_NAME.search(f) or os.path.islink(path):
                    continue
                ext = os.path.splitext(f)[1]
                if ext not in CODE_EXT:
                    if ext:
                        continue
                    try:
                        with open(path, "rb") as fh:
                            if fh.read(2) != b"#!":
                                continue
                    except OSError:
                        continue
                seen.add(real)
                yield path, ext


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True)
    ap.add_argument("--allow-file", action="append", default=[])
    ap.add_argument("--allow-grant-block", action="append", default=[])
    a = ap.parse_args()
    root = os.path.abspath(a.root)
    nfiles, bad = 0, 0
    for path, ext in candidates(root):
        nfiles += 1
        rel = os.path.relpath(path, root)
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                lines = fh.read().splitlines()
        except OSError as e:
            print(f"hallazgo: {rel}: ilegible ({e})")
            bad += 1
            continue
        state, in_block, granted = {}, False, False
        for no, line, code in logical_lines(lines, ext, state):
            if rel in a.allow_grant_block:
                if not in_block and MERGE_BLOCK_OPEN.match(line):
                    in_block, granted = True, False
                elif in_block and re.match(r"^fi\s*$", line):
                    in_block, granted = False, False
            if not code.strip():
                continue
            if in_block and GRANT_CHECK.search(code):
                granted = True
            found = hits(code)
            if not found:
                continue
            ok = rel in a.allow_file or (rel in a.allow_grant_block and in_block and granted)
            tag = "permitido" if ok else "hallazgo"
            print(f"{tag}: {rel}:{no}: {', '.join(found)}: {code.strip()[:160]}")
            bad += 0 if ok else 1
    print(f"ficheros analizados: {nfiles}")
    print(f"hallazgos: {bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
