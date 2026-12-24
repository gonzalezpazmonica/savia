"""Oráculo del invariante de SE-488 R3: la lectura de main, congelada.

Copia literal de `prepare`, `tokenize`, `Analyzer.check` y el juicio de `main()` de
scripts/lib/merge_path_guard.py en la base e21ec2b2 (lo que difiere en la rama). El
resto del analizador se toma del módulo actual. Es independiente de la lectura que
el guard lleve dentro, para que la prueba no se compare consigo misma.
"""
import importlib.util
import pathlib
import shlex

_PATH = pathlib.Path(__file__).resolve().parents[2] / "scripts/lib/merge_path_guard.py"
_spec = importlib.util.spec_from_file_location("merge_path_guard_oracle", _PATH)
mpg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mpg)


def prepare(text: str) -> tuple[str, list[str]]:
    out: list[str] = []
    subs: list[str] = []
    i, n, state = 0, len(text), None
    while i < n:
        c = text[i]
        if state == "'":
            out.append(c)
            if c == "'":
                state = None
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            out.append(text[i:i + 2])
            i += 2
            continue
        if state is None and c == "#" and (i == 0 or text[i - 1] in " \t\n;&|()"):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(text[i:j])
            i = j
            continue
        if state is None and c == "'":
            state = "'"
            out.append(c)
            i += 1
            continue
        if c == '"':
            state = None if state == '"' else '"'
            out.append(c)
            i += 1
            continue
        nxt = text[i + 1] if i + 1 < n else ""
        if c == "$" and state is None and nxt == "'":
            dec, i = mpg._ansi_c(text, i + 2)
            out.append("'" + dec.replace("'", "'\\''") + "'")
            continue
        if c == "$" and state is None and nxt == '"':
            i += 1
            continue
        if (c == "$" or (c in "<>" and state is None)) and nxt == "(":
            inner, i = mpg._paren(text, i + 2)
            subs.append(inner)
            out.append(mpg.SUBST)
            continue
        if c == "`":
            inner, i = mpg._backtick(text, i + 1)
            subs.append(inner)
            out.append(mpg.SUBST)
            continue
        if c == "$" and (nxt == "{" or nxt.isalnum() or (nxt and nxt in "_@*#?$!-")):
            out.append(mpg.MARK + "$")
            i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out), subs


def tokenize(text: str) -> list[str]:
    lex = shlex.shlex(text, posix=True, punctuation_chars=mpg.PUNCT)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = "#"
    return list(lex)


class MainAnalyzer(mpg.Analyzer):
    def check(self, text: str, depth: int = 0) -> None:
        if depth > mpg.MAX_DEPTH:
            raise mpg.Blocked("anidamiento de shells demasiado profundo para inspeccionarlo")
        try:
            prepared, subs = prepare(text)
            toks = tokenize(prepared)
        except ValueError:
            self.text_check(text, "orden no tokenizable")
            return
        self.subs_all.extend(subs)
        self.collect_values(toks, depth)
        for sub in subs:
            self.check(sub, depth + 1)
        for seg in mpg.segments(toks):
            self.check_words(seg, depth)


def main_blocks(text: str) -> bool:
    """True si main no deja pasar la orden (bloquea o el analizador falla: fail-closed)."""
    an = MainAnalyzer()
    an.text = text
    try:
        an.check(text)
        an.finish()
        if an.stdin_shell:
            if mpg.ENCODED_RE.search(mpg.plain(text)):
                return True
            an.text_check(text, "shell que lee de stdin, source o at")
    except Exception:  # Blocked o fallo del analizador: el hook bloquea ambos
        return True
    return False
