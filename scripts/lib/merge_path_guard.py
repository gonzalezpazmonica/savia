#!/usr/bin/env python3
"""merge_path_guard.py — P1-5: fusión y autoaprobación de PRs por caminos alternativos.

Lee una orden de shell por stdin y decide si FUSIONA o APRUEBA una PR de GitHub,
la escriba como la escriba. Normaliza antes de juzgar:

  - comillas y barras invertidas (``\\gh``, ``"gh"``, ``g'h'``): tokenizado POSIX;
  - rutas absolutas (``/usr/bin/gh``): se compara el nombre base;
  - envoltorios: ``command``, ``builtin``, ``env`` (opciones y VAR=valor),
    ``exec``, ``nohup``, ``time``, ``timeout``, ``nice``, ``ionice``, ``stdbuf``,
    ``setsid``, ``xargs``, ``sudo``/``doas``, ``find -exec`` y asignaciones previas;
  - subshells y sustituciones: ``( … )``, ``{ …; }``, ``$( … )``, acentos graves,
    también dentro de comillas dobles; ``bash|sh|zsh… -c``, ``eval``, ``env -S``;
  - una shell que lee la orden por stdin (``… | bash``, ``bash <<< …``) o
    ``source``: se juzga el texto entero sin comillas;
  - nombre de orden en variable (``$G pr merge``): cuenta como ``gh``.

Bloquea:
  - ``gh pr merge`` (cualquier forma, con ``-R``/``--repo`` antes del verbo);
  - ``gh pr review`` con ``--approve``/``-a`` (también ``-ca``);
  - ``gh api`` a ``pulls/<n>/merge`` con método distinto de GET o con campos,
    a ``repos/<o>/<r>/merges`` (fusión de rama) idem, y reseñas con event=APPROVE;
  - ``gh api graphql`` con mergePullRequest, enablePullRequestAutoMerge,
    enqueuePullRequest, mergeBranch, o addPullRequestReview/submitPullRequestReview
    con APPROVE; y GraphQL no inspeccionable (``query=@fichero``, ``--input``);
  - ``curl``/``wget``/``http`` con PUT/POST a esos mismos endpoints.

La fusión legítima va por ``scripts/merge-sprint.sh`` (grant firmado de la
operadora); su orden (``bash scripts/merge-sprint.sh run``) no contiene nada de esto.

Salida: 0 = permitido; 3 = bloqueado (motivo en stdout); otro código = error
(el hook lo trata como bloqueo: fail-closed).
"""
from __future__ import annotations

import os
import re
import shlex
import sys

MAX_DEPTH = 8
PUNCT = "();<>|&`\n"
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "mksh", "ash", "fish", "busybox"}
KEYWORDS = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until",
            "for", "in", "case", "esac", "!", "{", "}", "[[", "]]", "function", "select",
            "coproc"}
ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=")
# Envoltorio -> opciones que llevan valor (en la palabra siguiente).
WRAPPERS_SIMPLE = {"command", "builtin", "nohup", "setsid", "exec", "time", "sudo",
                   "doas", "unbuffer", "chronic", "caffeinate", "systemd-run", "flock",
                   "stdbuf", "ionice", "nice", "timeout", "xargs", "env", "run0",
                   "torsocks", "proxychains", "proxychains4", "strace", "ltrace",
                   "watch", "script"}
VALUE_OPTS = {
    "exec": {"-a"},
    "time": {"-f", "-o", "--format", "--output"},
    "sudo": {"-u", "-g", "-C", "-D", "-h", "-p", "-r", "-t", "-U", "--user", "--group",
             "--chdir", "--host", "--prompt", "--role", "--type", "--other-user"},
    "doas": {"-u", "-C"},
    "nice": {"-n", "--adjustment"},
    "ionice": {"-c", "-n", "-p", "-P", "-u", "--class", "--classdata"},
    "stdbuf": {"-i", "-o", "-e", "--input", "--output", "--error"},
    "timeout": {"-s", "-k", "--signal", "--kill-after"},
    "xargs": {"-I", "-i", "-L", "-l", "-n", "-P", "-s", "-d", "-E", "-e", "-a",
              "--arg-file", "--delimiter", "--max-args", "--max-procs", "--max-lines",
              "--max-chars", "--replace", "--eof", "--process-slot-var"},
    "env": {"-u", "--unset", "-C", "--chdir", "-S", "--split-string"},
    "flock": {"-w", "--timeout", "-E", "--conflict-exit-code", "-c", "--command"},
    "systemd-run": {"-u", "--unit", "-p", "--property", "-E", "--setenv", "--slice",
                    "-M", "--machine", "-H", "--host", "--description", "--uid", "--gid",
                    "--working-directory", "--nice"},
    "watch": {"-n", "--interval", "-d"},
    "strace": {"-e", "-o", "-p", "-s", "-u", "-E"},
    "ltrace": {"-e", "-o", "-p", "-s", "-u"},
    "script": {"-c", "--command", "-t", "-T", "-I", "-O", "-B"},
}
PR_VALUE_FLAGS = {"-R", "--repo"}
API_VALUE_FLAGS = {"-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field",
                   "-q", "--jq", "-t", "--template", "--input", "--hostname", "--cache",
                   "-p", "--preview"}
FIELD_FLAGS = {"-f", "--raw-field", "-F", "--field"}
MERGE_EP = re.compile(r"(^|/)pulls/[^/?#\s]+/merge/?($|[?#])", re.I)
BRANCH_MERGE_EP = re.compile(r"(^|/)repos/[^/\s]+/[^/\s]+/merges/?($|[?#])", re.I)
REVIEW_EP = re.compile(r"(^|/)pulls/[^/?#\s]+/reviews(/[^/?#\s]+/events)?/?($|[?#])", re.I)
GQL_MERGE = re.compile(r"\b(mergepullrequest|enablepullrequestautomerge|enqueuepullrequest|mergebranch)\b", re.I)
GQL_REVIEW = re.compile(r"\b(addpullrequestreview|submitpullrequestreview)\b", re.I)
APPROVE_WORD = re.compile(r"\bapprove\b", re.I)
# Texto plano (sin comillas ni barras) para cuando una shell lee de stdin.
TEXT_RULES = [
    re.compile(r"(^|[^\w-])gh\s+pr\s+(-\S+\s+(\S+\s+)?)*merge(\s|$)", re.I),
    re.compile(r"(^|[^\w-])gh\s+pr\s+review\b.*(\s--approve\b|\s-[a-z]*a\b)", re.I),
    re.compile(r"pulls/\S+/merge\b", re.I),
    re.compile(r"repos/[^/\s]+/[^/\s]+/merges\b", re.I),
    GQL_MERGE,
]


class Blocked(Exception):
    pass


def tokenize(text: str) -> list[str]:
    lex = shlex.shlex(text, posix=True, punctuation_chars=PUNCT)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = "#"
    return list(lex)


def is_punct(tok: str) -> bool:
    return bool(tok) and all(c in PUNCT for c in tok)


def segments(tokens: list[str]) -> list[list[str]]:
    """Parte en órdenes simples. Las redirecciones consumen su destino."""
    segs: list[list[str]] = []
    cur: list[str] = []
    skip_next = False
    for tok in tokens:
        if skip_next and not is_punct(tok):
            skip_next = False
            continue
        skip_next = False
        if is_punct(tok):
            if set(tok) <= set("<>&") and ("<" in tok or ">" in tok) and tok not in ("<<<",):
                if tok.startswith("<<") and len(tok) == 2:
                    skip_next = True  # delimitador del heredoc
                else:
                    skip_next = True  # fichero de la redirección
                continue
            if tok == "<<<":
                cur.append(tok)
                continue
            if cur:
                segs.append(cur)
            cur = []
            continue
        cur.append(tok)
    if cur:
        segs.append(cur)
    return segs


def plain(text: str) -> str:
    text = text.replace("\\\r\n", "").replace("\\\n", "")
    return re.sub(r"[\"'\\]", "", text)


class Analyzer:
    def __init__(self) -> None:
        self.stdin_shell = False

    def check(self, text: str, depth: int = 0) -> None:
        if depth > MAX_DEPTH:
            raise Blocked("anidamiento de shells demasiado profundo para inspeccionarlo")
        try:
            toks = tokenize(text)
        except ValueError:
            # Comillas sin cerrar: no hay tokenizado fiable; se juzga el texto plano.
            self.text_check(text, "orden no tokenizable")
            return
        for seg in segments(toks):
            self.check_words(seg, depth)

    def text_check(self, text: str, why: str) -> None:
        p = plain(text)
        for rx in TEXT_RULES:
            if rx.search(p):
                raise Blocked(f"fusión o aprobación de PR en texto ejecutable ({why})")
        if GQL_REVIEW.search(p) and APPROVE_WORD.search(p):
            raise Blocked(f"aprobación de PR por GraphQL en texto ejecutable ({why})")

    def check_words(self, words: list[str], depth: int) -> None:
        # Sustituciones dentro de cualquier palabra (comillas dobles incluidas).
        for w in words:
            if "$(" in w or "`" in w or "<(" in w:
                inner = w.replace("$(", " ; ").replace("<(", " ; ").replace("`", " ; ")
                self.check(inner, depth + 1)
        words = self.unwrap(words, depth)
        if not words:
            return
        argv0 = words[0]
        name = os.path.basename(argv0) if "/" in argv0 else argv0
        args = words[1:]
        if name in SHELLS:
            self.shell(args, depth)
            return
        if name == "eval":
            self.check(" ".join(args), depth + 1)
            return
        if name in ("source", "."):
            self.stdin_shell = True
            return
        if name == "find":
            for i, a in enumerate(args):
                if a in ("-exec", "-execdir", "-ok", "-okdir"):
                    rest = []
                    for b in args[i + 1:]:
                        if b in (";", "+"):
                            break
                        rest.append(b)
                    self.check_words(rest, depth + 1)
            return
        if name in ("curl", "wget", "http", "https", "xh"):
            self.http_client(name, args)
            return
        if name == "gh" or argv0.startswith("$"):
            self.gh(args)

    def unwrap(self, words: list[str], depth: int) -> list[str]:
        i = 0
        while i < len(words):
            w = words[i]
            name = os.path.basename(w) if "/" in w else w
            if w in KEYWORDS or ASSIGN_RE.match(w):
                i += 1
                continue
            if name not in WRAPPERS_SIMPLE:
                break
            if name == "command" and i + 1 < len(words) and words[i + 1] in ("-v", "-V"):
                return []  # consulta, no ejecuta
            vopts = VALUE_OPTS.get(name, set())
            i += 1
            while i < len(words):
                o = words[i]
                if o == "--":
                    i += 1
                    break
                if name == "env" and ASSIGN_RE.match(o):
                    i += 1
                    continue
                if not o.startswith("-") or o == "-":
                    break
                if name == "env" and o in ("-S", "--split-string"):
                    self.check(" ".join(words[i + 1:]), depth + 1)
                    return []
                if name == "env" and o.startswith("--split-string="):
                    self.check(" ".join([o.split("=", 1)[1]] + words[i + 1:]), depth + 1)
                    return []
                if name in ("flock", "script") and o in ("-c", "--command"):
                    if i + 1 < len(words):
                        self.check(words[i + 1], depth + 1)
                    return []
                base = o.split("=", 1)[0]
                if "=" not in o and base in vopts:
                    i += 2
                elif len(o) > 2 and o[:2] in vopts and not o.startswith("--"):
                    i += 1  # -n5, -I{}
                else:
                    i += 1
            if name == "timeout" and i < len(words):
                i += 1  # DURACIÓN
            elif name == "flock" and i < len(words):
                i += 1  # fichero de bloqueo
            elif name == "watch":
                self.check(" ".join(words[i:]), depth + 1)
                return []
        return words[i:]

    def shell(self, args: list[str], depth: int) -> None:
        i = 0
        script = None
        while i < len(args):
            a = args[i]
            if a == "--":
                i += 1
                break
            if a in ("-o", "+o", "-O", "+O", "--rcfile", "--init-file"):
                i += 2
                continue
            if a.startswith("-") and not a.startswith("--") and "c" in a[1:]:
                script = args[i + 1] if i + 1 < len(args) else ""
                break
            if a.startswith("-") or a.startswith("+"):
                i += 1
                continue
            break
        if script is not None:
            self.check(script, depth + 1)
            return
        positional = [a for a in args[i:] if a != "<<<"]
        if "<<<" in args:
            j = args.index("<<<")
            if j + 1 < len(args):
                self.check(args[j + 1], depth + 1)
            return
        if not positional or positional[0] in ("-", "/dev/stdin", "-s"):
            self.stdin_shell = True

    def gh(self, args: list[str]) -> None:
        pos = self.positionals(args, PR_VALUE_FLAGS)
        if not pos:
            return
        top = pos[0][1]
        if top == "pr" and len(pos) > 1:
            verb = pos[1][1]
            if verb == "merge":
                raise Blocked("gh pr merge: la fusión solo va por scripts/merge-sprint.sh con grant de la operadora")
            if verb == "review" and self.approves(args[pos[1][0] + 1:]):
                raise Blocked("gh pr review --approve: no puedes aprobar una PR (autoaprobación)")
        elif top == "api":
            self.api(args[pos[0][0] + 1:])

    @staticmethod
    def positionals(args: list[str], value_flags: set[str]) -> list[tuple[int, str]]:
        out = []
        skip = False
        for idx, a in enumerate(args):
            if skip:
                skip = False
                continue
            if a.startswith("-") and a != "-":
                if "=" not in a and a in value_flags:
                    skip = True
                continue
            out.append((idx, a))
        return out

    @staticmethod
    def approves(args: list[str]) -> bool:
        for a in args:
            if a == "--approve" or a.startswith("--approve="):
                return not a.lower().endswith("=false")
            if a.startswith("-") and not a.startswith("--"):
                for ch in a[1:]:
                    if ch == "a":
                        return True
                    if ch in "cr":
                        continue
                    break  # -b, -F… llevan valor: el resto es el valor
        return False

    def api(self, args: list[str]) -> None:
        method = None
        fields: list[str] = []
        has_input = False
        endpoint = None
        i = 0
        while i < len(args):
            a = args[i]
            nxt = args[i + 1] if i + 1 < len(args) else ""
            if a in ("-X", "--method"):
                method = nxt
                i += 2
                continue
            if a.startswith("--method="):
                method = a.split("=", 1)[1]
            elif a.startswith("-X") and len(a) > 2:
                method = a[2:]
            elif a in FIELD_FLAGS:
                fields.append(nxt)
                i += 2
                continue
            elif any(a.startswith(f + "=") for f in ("--raw-field", "--field")):
                fields.append(a.split("=", 1)[1])
            elif (a.startswith("-f") or a.startswith("-F")) and len(a) > 2:
                fields.append(a[2:])
            elif a == "--input" or a.startswith("--input="):
                has_input = True
                if a == "--input":
                    i += 2
                    continue
            elif a.startswith("-") and a != "-":
                if "=" not in a and a in API_VALUE_FLAGS:
                    i += 2
                    continue
            elif endpoint is None:
                endpoint = a
            i += 1
        endpoint = endpoint or ""
        m = (method or "").upper()
        writes = (m not in ("", "GET", "HEAD")) or bool(fields) or has_input
        if endpoint.lower() in ("graphql", "/graphql") or endpoint.lower().endswith("/graphql"):
            body = " ".join(fields)
            if has_input or any(f.startswith("@") or "=@" in f for f in fields):
                raise Blocked("gh api graphql con consulta desde fichero: no se puede inspeccionar (fail-closed)")
            if GQL_MERGE.search(body):
                raise Blocked("gh api graphql: mutación de fusión de PR prohibida fuera de merge-sprint")
            if GQL_REVIEW.search(body) and APPROVE_WORD.search(body):
                raise Blocked("gh api graphql: aprobación de PR prohibida (autoaprobación)")
            return
        self.rest(endpoint, writes, fields, has_input)

    def rest(self, endpoint: str, writes: bool, fields: list[str], has_input: bool) -> None:
        if not writes:
            return
        if MERGE_EP.search(endpoint):
            raise Blocked("API REST de fusión de PR (pulls/<n>/merge) prohibida fuera de merge-sprint")
        if BRANCH_MERGE_EP.search(endpoint):
            raise Blocked("API REST de fusión de rama (repos/<o>/<r>/merges) prohibida")
        if REVIEW_EP.search(endpoint):
            if has_input:
                raise Blocked("reseña de PR con cuerpo desde fichero: no se puede inspeccionar (fail-closed)")
            if any(re.match(r"(?i)^event=@?approve\b", f) or f.startswith("@") for f in fields):
                raise Blocked("API REST de reseña con event=APPROVE prohibida (autoaprobación)")

    def http_client(self, name: str, args: list[str]) -> None:
        method = None
        data = False
        urls = []
        i = 0
        while i < len(args):
            a = args[i]
            nxt = args[i + 1] if i + 1 < len(args) else ""
            if a in ("-X", "--request"):
                method = nxt
                i += 2
                continue
            if a.startswith("-X") and len(a) > 2:
                method = a[2:]
            elif a.startswith("--request=") or a.startswith("--method="):
                method = a.split("=", 1)[1]
            elif a in ("-d", "--data", "--data-raw", "--data-binary", "--json", "-F", "--form",
                       "-T", "--upload-file", "--post-data", "--body-data", "--post-file", "--body-file"):
                data = True
                i += 2
                continue
            elif a.startswith(("--data", "--json", "--post-", "--body-")):
                data = True
            elif a in ("-H", "--header", "-o", "--output", "-u", "--user", "-A", "--user-agent",
                       "-e", "--referer", "-b", "--cookie", "-c", "--cookie-jar", "-w", "--write-out",
                       "-K", "--config", "-m", "--max-time", "--connect-timeout", "-x", "--proxy",
                       "-O", "--output-document", "--header=", "--method"):
                if a == "--method":
                    method = nxt
                i += 2
                continue
            elif not a.startswith("-"):
                if name in ("http", "https", "xh") and method is None and a.isupper() and a.isalpha():
                    method = a
                else:
                    urls.append(a)
            i += 1
        m = (method or "").upper()
        writes = (m not in ("", "GET", "HEAD")) or data
        for u in urls:
            path = re.sub(r"^[a-z]+://[^/]+", "", u, flags=re.I)
            if u.lower().rstrip("/").endswith("/graphql") and writes:
                raise Blocked(f"{name} a la API GraphQL de GitHub: no se puede inspeccionar (fail-closed)")
            self.rest(path, writes, [], data)


def main() -> int:
    raw = sys.stdin.buffer.read()
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode("utf-8", "replace")
    an = Analyzer()
    try:
        an.check(text)
        if an.stdin_shell:
            an.text_check(text, "shell que lee de stdin o source")
    except Blocked as exc:
        print(str(exc))
        return 3
    except RecursionError:
        print("orden demasiado anidada para inspeccionarla (fail-closed)")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
