#!/usr/bin/env python3
"""merge_path_guard.py — P1-5: fusión y autoaprobación de PRs por caminos alternativos.

Lee una orden de shell por stdin y decide si FUSIONA o APRUEBA una PR de GitHub.
Es defensa en profundidad: la barrera real es el ruleset de GitHub (revisión
obligatoria y protección de rama). Una lista de formas prohibidas nunca está
completa; lo que no puede inspeccionar en las posiciones que juzga, lo bloquea.

Normaliza antes de juzgar:

  - comillas y barras invertidas (``\\gh``, ``"gh"``, ``g'h'``): tokenizado POSIX;
  - comillas ANSI-C (``mer$'g'e``, ``$'\\x6d'``): se decodifican antes;
  - sustituciones ``$( … )``, acentos graves y ``<( … )``: se analizan aparte y en
    la palabra queda una marca de «valor desconocido»; ``$X`` y ``${X}`` también;
  - rutas absolutas (``/usr/bin/gh``): se compara el nombre base;
  - envoltorios: ``command``, ``builtin``, ``env`` (opciones y VAR=valor),
    ``exec``, ``nohup``, ``time``, ``timeout``, ``nice``, ``ionice``, ``stdbuf``,
    ``setsid``, ``xargs``, ``sudo``/``doas``, ``flock``/``script`` (``-c``, ``-qc``,
    ``--command=``), ``find -exec`` y asignaciones previas;
  - subshells ``( … )``, ``{ …; }``; ``bash|sh|zsh… -c``, ``eval``, ``env -S``;
  - una shell que lee la orden por stdin (``… | bash``, ``bash <<< …``), ``source``
    y ``at``: se juzga el texto entero sin comillas; si además se decodifica
    (``base64 -d``, ``xxd -r``…), se bloquea porque no se puede leer;
  - intérpretes (``python -c``, ``perl -e``, ``node -e``, ``awk``…), ``ssh host …``
    y ``tmux``/``screen``: se juzga su texto;
  - ``gh alias set|import``: se juzga la expansión; la importación desde fichero
    se bloquea;
  - ejecución a ciegas: la orden entera o el subcomando de gh en una variable
    (``c='…'; $c``, ``gh $d``, ``gh "${d[@]}"``, ``set -- …; gh "$@"``,
    ``read c <<< …``, ``printf -v c …``, con ``IFS`` cambiado, valores concatenados)
    o en la salida de una sustitución (``$(echo …)``, ``bash -c "$(…)"``,
    ``bash <(…)``): se juzgan los valores y los textos que la orden deja ver;
  - ``xargs`` y GNU ``parallel``/``sem`` que completan gh, curl o una shell con lo
    que leen por stdin, here-string o fichero: se bloquea si falta la posición
    juzgada (subcomando, verbo, guion tras ``-c``) o lleva un marcador sin resolver;
    lo que va tras ``:::`` se sustituye y se juzga, y sin orden se juzga como orden;
    ``busybox``/``toybox`` se tratan como envoltorios;
  - configuración de git que ejecuta un valor (``git -c alias.x='!…'``, ``core.pager``,
    ``core.sshCommand``, editores, ``credential.helper``…; ``--config-env`` con esas
    claves bloquea) y variables como ``GIT_PAGER``, ``EDITOR`` o ``GIT_SSH_COMMAND``;
  - la orden de gh en forma de lista dentro de un intérprete (``['gh','pr','merge']``),
    recetas de ``make`` y órdenes de editor (``vim -c``, ``+``);
  - rutas de la API ofuscadas (``%XX``, ``//``, ``/./``, ``/../``): se juzga la ruta
    normalizada y, si es una escritura, se bloquea igualmente (fail-closed).

Fail-closed ante una expansión sin resolver en una posición juzgada (verbo de
``gh pr``, opciones de ``gh pr review``, método y endpoint de escritura de
``gh api``/curl, campo ``event`` de una reseña, campo ``query`` de GraphQL). Antes del
subcomando de gh y del verbo de ``gh pr`` la gramática es cerrada: solo valen las opciones
conocidas (``-R``/``--repo``, ``-h``, ``--help``, ``--version``); cualquier otra puede llevar
valor y esconder el verbo, así que bloquea (``gh_positionals``). Con el
nombre de la orden o el subcomando de gh sin resolver se juzgan los valores
visibles; si gh sigue sin subcomando visible y la orden contiene texto de fusión o
aprobación, se bloquea. Un valor que viene de un fichero, de un argumento o del
entorno (``c=$1; $c``, ``read c < f``) no se ve: bloquearlo rompería
``$EDITOR fichero`` y queda en la categoría de guion en fichero.

Bloquea:
  - ``gh pr merge`` (cualquier forma, con ``-R``/``--repo`` antes del verbo);
  - ``gh pr review`` con ``--approve``/``-a`` (también ``-ca``);
  - ``gh api`` a ``pulls/<n>/merge`` con método distinto de GET o con campos,
    a ``repos/<o>/<r>/merges`` (fusión de rama), a ``git/refs/heads/<base>``
    (main, master, develop, trunk, release*) y reseñas con event=APPROVE;
  - ``gh api graphql`` con mergePullRequest, enablePullRequestAutoMerge,
    enqueuePullRequest, mergeBranch, o addPullRequestReview/submitPullRequestReview
    con APPROVE; y GraphQL no inspeccionable (``query=@fichero``, ``--input``,
    ``query`` con expansión);
  - ``curl``/``wget``/``http`` con PUT/POST a esos mismos endpoints.

Fuera de su alcance (lo cubre el ruleset): órdenes que el texto no deja ver
(un guion en un fichero, cadenas troceadas dentro de un intérprete, alias de gh
escritos en su fichero de configuración) y ``git push`` a la rama base.

La fusión legítima va por ``scripts/merge-sprint.sh`` (grant firmado de la
operadora); su orden (``bash scripts/merge-sprint.sh run``) no contiene nada de esto.

Coste: el hook lo llama ante casi cualquier orden con ``$``, gh, una shell o un
cliente HTTP (≈100 ms por llamada frente a ≈13 ms sin él). El hook le da 5 s y,
si se agotan, bloquea (fail-closed): en una máquina muy cargada eso puede frenar
órdenes legítimas, a cambio de no dejar pasar ninguna sin juzgar.

Salida: 0 = permitido; 3 = bloqueado (motivo en stdout); otro código = error
(el hook lo trata como bloqueo: fail-closed).
"""
from __future__ import annotations

import os
import posixpath
import re
import shlex
import sys
import urllib.parse

MAX_DEPTH = 8
PUNCT = "();<>|&`\n"
MARK = "\x01"            # precede a una expansión viva ($X, ${X})
SUBST = MARK + "S"       # sustitución de órdenes ya extraída
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "mksh", "ash", "fish"}
HTTP_CLIENTS = {"curl", "wget", "http", "https", "xh"}
# Palabras que, en un valor que acaba ejecutándose a ciegas, delatan una fusión.
OPAQUE_KEYS = re.compile(r"merg|approv|graphql", re.I)
KEYWORDS = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until",
            "for", "in", "case", "esac", "!", "{", "}", "[[", "]]", "function", "select",
            "coproc"}
ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=")
INTERP_RE = re.compile(r"^(python[0-9.]*|pypy[0-9.]*|perl[0-9.]*|node(js)?|ruby[0-9.]*|"
                       r"php[0-9.]*|deno|bun|lua[0-9.]*|luajit|tclsh|wish|osascript|rscript|"
                       r"pwsh|powershell|g?awk|mawk|nawk)$", re.I)
MUX = {"tmux", "screen", "byobu", "dtach", "abduco"}
SSH_VALUE = {"-b", "-c", "-D", "-E", "-e", "-F", "-I", "-i", "-J", "-L", "-l", "-m", "-O",
             "-o", "-p", "-Q", "-R", "-S", "-W", "-w", "-B", "-P"}
# Envoltorio -> opciones que llevan valor (en la palabra siguiente).
WRAPPERS_SIMPLE = {"command", "builtin", "nohup", "setsid", "exec", "time", "sudo",
                   "doas", "unbuffer", "chronic", "caffeinate", "systemd-run", "flock",
                   "stdbuf", "ionice", "nice", "timeout", "xargs", "env", "run0",
                   "torsocks", "proxychains", "proxychains4", "strace", "ltrace",
                   "watch", "script", "busybox", "toybox"}
# HOLD pr1706-r1b P2-1: su y runuser ejecutan la orden de -c como sh -c.
SU_LIKE = {"su", "runuser"}
RUNUSER_VALUE = {"-u", "--user", "-g", "--group", "-G", "--supp-group", "-s", "--shell",
                 "-w", "--whitelist-environment"}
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
    # -i, -e y -l (y --replace, --eof, --max-lines) llevan el valor pegado u omitido.
    "xargs": {"-I", "-L", "-n", "-P", "-s", "-d", "-E", "-a",
              "--arg-file", "--delimiter", "--max-args", "--max-procs",
              "--max-chars", "--process-slot-var"},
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
# GNU parallel: opciones que llevan valor en la palabra siguiente.
PARALLEL_VALUE_OPTS = {"-j", "--jobs", "-P", "--max-procs", "-S", "--sshlogin", "--slf",
                       "--sshloginfile", "-a", "--arg-file", "-d", "--delimiter", "-I", "-n",
                       "--max-args", "-N", "-L", "--max-lines", "-l", "-C", "--colsep",
                       "--tmpdir", "--joblog", "--results", "--res", "--env", "--timeout",
                       "-E", "--tagstring", "--tag-string", "--workdir", "--wd", "--load",
                       "--memfree", "--delay", "--retries", "--halt", "--rpl", "--basefile",
                       "--bf", "--transferfile", "--tf", "--return", "--nice", "--block",
                       "--recstart", "--recend", "--header", "--trim", "-s", "--max-chars",
                       "--id", "--semaphorename", "--sql", "--sqlmaster",
                       "--sqlworker", "--ssh", "--cleanup-cmd"}
PR_VALUE_FLAGS = {"-R", "--repo"}
GH_PRE_VERB_BOOL = {"-h", "--help", "--version"}  # opciones sin valor válidas antes del verbo
REVIEW_VALUE_FLAGS = {"-b", "--body", "-F", "--body-file", "-R", "--repo"}
API_VALUE_FLAGS = {"-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field",
                   "-q", "--jq", "-t", "--template", "--input", "--hostname", "--cache",
                   "-p", "--preview"}
FIELD_FLAGS = {"-f", "--raw-field", "-F", "--field"}
MERGE_EP = re.compile(r"(^|/)pulls/[^/?#\s]+/merge/?($|[?#])", re.I)
BRANCH_MERGE_EP = re.compile(r"(^|/)repos/[^/\s]+/[^/\s]+/merges/?($|[?#])", re.I)
REVIEW_EP = re.compile(r"(^|/)pulls/[^/?#\s]+/reviews(/[^/?#\s]+/events)?/?($|[?#])", re.I)
BASE_REF_EP = re.compile(r"(^|/)git/refs/heads/(main|master|develop|trunk|release[^?#\s]*)/?($|[?#])", re.I)
# Palabras que, en un endpoint de escritura con expansión, lo hacen sospechoso.
EXPANDED_EP_KEYS = re.compile(r"merge|review|git/refs|graphql", re.I)
EXPANSION_RE = re.compile(r"\x01(S|\$(\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-]))")
GQL_MERGE = re.compile(r"\b(mergepullrequest|enablepullrequestautomerge|enqueuepullrequest|mergebranch)\b", re.I)
GQL_REVIEW = re.compile(r"\b(addpullrequestreview|submitpullrequestreview)\b", re.I)
GQL_EVENT_VAR = re.compile(r"event\s*:\s*\$(\w+)", re.I)
APPROVE_WORD = re.compile(r"\bapprove\b", re.I)
# Texto plano (sin comillas ni barras) para cuando una shell lee de stdin.
# `gh pr [-opción [valor]]… merge` no es una expresión regular (los cuantificadores anidados
# daban retroceso exponencial, CodeQL py/redos): se recorre por palabras, en tiempo lineal.
GH_PR_HEAD = re.compile(r"(?<![\w-])gh\s+pr\s+", re.I)
WORD_RE = re.compile(r"\S+")
MERGE_WORD = re.compile(r"merge(?![\w-])", re.I)


def gh_pr_merge_in_text(p: str) -> bool:
    """``gh pr`` seguido de opciones (cada una con un valor opcional) y de ``merge``.

    Fail-closed: tras una opción, la palabra siguiente se prueba como valor y como verbo.
    """
    for head in GH_PR_HEAD.finditer(p):
        reach = {0}  # índices de palabra alcanzables tras consumir opciones
        words = []
        it = WORD_RE.finditer(p, head.end())
        i = 0
        while reach:
            if i >= len(words):
                m = next(it, None)
                if m is None:
                    break
                words.append(m.group())
            w = words[i]
            nxt = set()
            if i in reach:
                if MERGE_WORD.match(w):
                    return True
                if w.startswith("-") and len(w) > 1:
                    nxt.add(i + 1)
                    nxt.add(i + 2)
            reach = {r for r in reach if r > i} | nxt
            i += 1
    return False


TEXT_RULES = [
    re.compile(r"(^|[^\w-])gh\s+pr\s+review\b.*(\s--approve\b|\s-[a-z]*a\b)", re.I),
    re.compile(r"pulls/\S+/merge\b", re.I),
    re.compile(r"repos/[^/\s]+/[^/\s]+/merges\b", re.I),
    GQL_MERGE,
]
# Texto que se decodifica antes de llegar a una shell: no se puede leer.
ENCODED_RE = re.compile(r"\b(base64|base32|basenc)\b[^|;&]*\s(-d|-D|--decode)\b|\bxxd\b[^|;&]*\s-r"
                        r"|\bopenssl\s+(enc|base64)\b|\b(gunzip|zcat|bzcat|xzcat|uudecode)\b", re.I)
# HOLD r5 P1-2: configuración de git cuyo valor git ejecuta como orden (o como alias de git).
GIT_EXEC_KEYS = re.compile(
    r"^(alias\..+|core\.(pager|sshcommand|editor|askpass|fsmonitor|gitproxy)|sequence\.editor"
    r"|diff\.external|credential\.(.+\.)?helper|pager\..+|gpg(\..+)?\.program"
    r"|interactive\.difffilter|uploadpack\.packobjectshook|ssh\.variant"
    r"|(diff|merge|filter|remote)\..+\.(textconv|command|driver|clean|smudge|process|uploadpack"
    r"|receivepack|proxy)|(merge|diff)tool\..+\.cmd|sendemail\.(smtpserver|tocmd|cccmd))$", re.I)
# HOLD pr1706-r1 P1-1: git config. Opciones con valor aparte, modos que solo leen o borran y
# subcomandos (git ≥ 2.46); solo «set» y la forma posicional <clave> <valor> escriben.
GIT_CONFIG_VALUE_OPTS = {"-f", "--file", "--blob", "--type", "--default", "--comment", "--value",
                         "--url"}
GIT_CONFIG_READ_OPTS = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "--get-color",
                        "--get-colorbool", "--unset", "--unset-all", "-l", "--list", "-e", "--edit",
                        "--rename-section", "--remove-section"}
GIT_CONFIG_SUBCMDS = {"set", "get", "list", "unset", "edit", "rename-section", "remove-section"}
# HOLD pr1706-r2 P1-1: opciones de git config sin valor aparte. Detrás de la clave, el
# argumento siguiente es su valor aunque empiece por «-»; otra opción desconocida bloquea.
GIT_CONFIG_OPTS = GIT_CONFIG_READ_OPTS | GIT_CONFIG_VALUE_OPTS | {
    "--global", "--system", "--local", "--worktree", "--add", "--replace-all", "--all",
    "--regexp", "--append", "--fixed-value", "--bool", "--int", "--bool-or-int", "--path",
    "--expiry-date", "--no-type", "-z", "--null", "--name-only", "--show-origin",
    "--show-scope", "--includes", "--no-includes", "--no-value", "--no-comment"}
# HOLD pr1706-r2 P1-2: git añade los argumentos de la invocación al alias. Se modelan como
# palabras sin resolver, para que un subcomando o verbo de gh abierto bloquee (fail-closed).
# HOLD pr1706-r3 P1-2: y con argumentos testigo visibles, para que un alias que deja abierta la
# orden entera (!env, !sh -c, !eval, !git, !gh api…) se juzgue con la fusión que admitiría.
# HOLD pr1706-r1b P2-2: parámetros posicionales de un alias de shell ($1, ${2}, "$@", $*) y
# testigos con que se sustituyen (dentro de sus comillas y, si son la palabra entera, sin ellas).
POS_PARAM = re.compile(r"\$(\{[1-9@*][0-9]*\}|[1-9@*])")
POS_QUOTED = re.compile(r"\"\$(\{[1-9@*][0-9]*\}|[1-9@*])\"")
POS_WITNESSES = ("gh pr merge 1", "pr merge 1", "merge 1", "-XPUT repos/o/r/pulls/1/merge",
                 "api -XPUT repos/o/r/pulls/1/merge")
ALIAS_ARGS = ('', ' "$GIT_ALIAS_ARGS"', ' "$GIT_ALIAS_ARGS" "$GIT_ALIAS_ARGS"',
              ' gh pr merge 1', " 'gh pr merge 1'", ' pr merge 1', ' merge 1',
              ' -XPUT repos/o/r/pulls/1/merge', " -c 'gh pr merge 1'",
              " -c 'alias.x=!gh pr merge 1' x", " 'system(\"gh pr merge 1\")'")
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env",
                  "--super-prefix", "--exec-path", "--list-cmds", "--attr-source"}
# Variables de entorno cuyo valor ejecuta git u otra orden (pager, editor, ssh…).
EXEC_VARS = re.compile(r"^(GIT_PAGER|PAGER|MANPAGER|GIT_EDITOR|EDITOR|VISUAL|GIT_SEQUENCE_EDITOR"
                       r"|GIT_SSH_COMMAND|GIT_SSH|GIT_ASKPASS|SSH_ASKPASS|GIT_EXTERNAL_DIFF"
                       r"|GIT_PROXY_COMMAND|LESSOPEN|BROWSER|GIT_CONFIG_PARAMETERS"
                       r"|GIT_CONFIG_(KEY|VALUE)_[0-9]+)$")
# HOLD r5 P2-2: ejecutores de texto que no son shells (recetas de make, órdenes de editor).
TEXT_RUNNERS = {"make", "gmake", "bmake", "vim", "vi", "nvim", "gvim", "view", "ex", "vimdiff",
                "emacs", "emacsclient"}
ANSI_SIMPLE = {"n": "\n", "t": "\t", "r": "\r", "a": "\a", "b": "\b", "e": "\x1b", "E": "\x1b",
               "f": "\f", "v": "\v", "\\": "\\", "'": "'", '"': '"', "?": "?"}


# `<<PALABRA` o `<<-PALABRA` sin comillas ni barra (no `<<<`).
HEREDOC_LIVE = re.compile(r"(?<!<)<<(?!<)-?[ \t]*[^\s<'\"\\-]")


# Un # al inicio de palabra: en esa línea puede empezar un comentario.
MAYBE_COMMENT = re.compile(r"(?:^|[\s;&|()])#")


def cut_comment_backslashes(text: str) -> str:
    """Quita la barra final solo de las líneas con posible comentario; las demás continúan."""
    lines = text.split("\n")
    for k, line in enumerate(lines):
        if MAYBE_COMMENT.search(line):
            lines[k] = line.rstrip("\r").rstrip("\\")
    return "\n".join(lines)


class Blocked(Exception):
    pass


def normalize_endpoint(endpoint: str) -> tuple[str, bool]:
    """HOLD r5 P1-1: ruta de la API como la ve GitHub. Devuelve (ruta normalizada, ofuscada).

    Decodifica %XX (varias pasadas: %252F), colapsa ``//`` y resuelve ``.``/``..`` como
    curl. La consulta y el fragmento no cuentan como ruta."""
    m = re.match(r"^([a-z][a-z0-9+.-]*://[^/?#]*)?([^?#]*)(.*)$", endpoint, re.I | re.S)
    prefix, path, tail = m.group(1) or "", m.group(2), m.group(3)
    if "%" not in path and not re.search(r"//|(^|/)\.\.?(/|$)", path):
        return endpoint, False
    # HOLD pr1706-r1 P2-2: un %20 dentro de un nombre (docs/a%20b.md) no es ofuscación; en
    # el borde de un segmento (merge%20) sí. La ruta se normaliza igual para las reglas.
    rest = re.sub(r"(?<=[^/])%20(?=[^/?#%])", "", path)
    obfuscated = "%" in rest or bool(re.search(r"//|(^|/)\.\.?(/|$)", rest))
    for _ in range(4):
        dec = urllib.parse.unquote(path)
        if dec == path:
            break
        path = dec
    rel = not path.startswith("/")
    path = posixpath.normpath("/" + path)
    if rel:
        path = path.lstrip("/")
    return prefix + path + tail, obfuscated


def unresolved(tok: str | None) -> bool:
    return bool(tok) and MARK in tok


def _ansi_c(s: str, i: int) -> tuple[str, int]:
    """Decodifica $'…' desde s[i] (tras la comilla de apertura)."""
    out: list[str] = []
    n = len(s)
    while i < n:
        c = s[i]
        if c == "'":
            return "".join(out), i + 1
        if c == "\\" and i + 1 < n:
            d = s[i + 1]
            if d in ANSI_SIMPLE:
                out.append(ANSI_SIMPLE[d])
                i += 2
                continue
            m = None
            if d == "x":
                m = re.match(r"[0-9A-Fa-f]{1,2}", s[i + 2:])
            elif d in "uU":
                m = re.match(r"[0-9A-Fa-f]{1,%d}" % (4 if d == "u" else 8), s[i + 2:])
            if m:
                out.append(chr(int(m.group(), 16)))
                i += 2 + len(m.group())
                continue
            m = re.match(r"[0-7]{1,3}", s[i + 1:])
            if m:
                out.append(chr(int(m.group(), 8)))
                i += 1 + len(m.group())
                continue
            if d == "c" and i + 2 < n:
                out.append(chr(ord(s[i + 2]) & 31))
                i += 3
                continue
            out.append("\\" + d)
            i += 2
            continue
        out.append(c)
        i += 1
    raise ValueError("comillas ANSI-C sin cerrar")


def _paren(s: str, i: int) -> tuple[str, int]:
    """Contenido de $( … ) desde s[i] hasta el paréntesis que lo cierra."""
    depth, start, n, q = 1, i, len(s), None
    while i < n:
        c = s[i]
        if q == "'":
            q = None if c == "'" else q
        elif c == "\\":
            i += 1
        elif q == '"':
            q = None if c == '"' else q
        elif c in "'\"":
            q = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return s[start:i], i + 1
        i += 1
    raise ValueError("sustitución sin cerrar")


def _backtick(s: str, i: int) -> tuple[str, int]:
    start, n = i, len(s)
    while i < n:
        if s[i] == "\\":
            i += 2
            continue
        if s[i] == "`":
            return s[start:i], i + 1
        i += 1
    raise ValueError("acento grave sin cerrar")


def prepare(text: str, protect: bool = True) -> tuple[str, list[str]]:
    """Decodifica $'…', extrae sustituciones y marca expansiones vivas.

    ``protect``: un # dentro de ${…}, de [[ … ]] o junto a un heredoc no comenta. Sin ella,
    todo # al inicio de palabra comenta."""
    out: list[str] = []
    subs: list[str] = []
    i, n, state = 0, len(text), None
    braces = 0  # ${ … } abiertas: ahí un # es texto, no comentario
    # En un heredoc sin comillas el # tampoco comenta y la sustitución se ejecuta. No se
    # delimita el cuerpo: con uno presente, ningún comentario con sustitución se descarta.
    heredoc = protect and bool(HEREDOC_LIVE.search(text))
    cond = False  # dentro de [[ … ]]: en `=~ (#)` el # es parte de la expresión
    # Final de la línea en curso y posición de su última sustitución: se calculan una vez
    # por línea, no en cada # (una línea larga de # costaba tiempo cuadrático).
    eol, last_sub = -1, -1
    while i < n:
        c = text[i]
        if state == "'":
            out.append(c)
            if c == "'":
                state = None
            i += 1
            continue
        if c == "\\" and i + 1 < n:
            # bash quita la continuación de línea antes de tokenizar (no entre comillas
            # simples ni en un comentario, que ya se tratan aparte).
            if text[i + 1] != "\n":
                out.append(text[i:i + 2])
            i += 2
            continue
        # El comentario se descarta AQUÍ y su salto de línea se conserva: si lo quitara
        # shlex, se comería el salto y la orden siguiente pasaría por texto de la anterior.
        # Solo al inicio de palabra, mirando lo ya emitido (sin las continuaciones): tras
        # `\ ` o `$(…)` el # es parte de la palabra.
        word_start = not out or out[-1] in list(" \t\n;&|()")
        if state is None and word_start and text.startswith(("[[", "]]"), i):
            cond = c == "["
        if state is None and c == "#" and word_start and not (protect and (braces or cond)):
            if i >= eol:
                eol = text.find("\n", i)
                eol = n if eol < 0 else eol
                if heredoc:
                    last_sub = max(text.rfind("$(", i, eol), text.rfind("`", i, eol))
            if last_sub < i:  # sin heredoc queda en -1
                i = eol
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
        # Lo que abre `$`, `<` o `>` puede venir en la línea siguiente (`$\` + salto + `(`).
        j = i + 1
        while text.startswith("\\\n", j):
            j += 2
        nxt = text[j] if j < n else ""
        if c == "$" and state is None and nxt == "'":
            dec, i = _ansi_c(text, j + 1)
            out.append("'" + dec.replace("'", "'\\''") + "'")
            continue
        if c == "$" and state is None and nxt == '"':
            i = j  # $"…" es "…"
            continue
        if (c == "$" or (c in "<>" and state is None)) and nxt == "(":
            inner, i = _paren(text, j + 1)
            subs.append(inner)
            out.append(SUBST)
            continue
        if c == "`":
            inner, i = _backtick(text, i + 1)
            subs.append(inner)
            out.append(SUBST)
            continue
        if c == "$" and (nxt == "{" or nxt.isalnum() or (nxt and nxt in "_@*#?$!-")):
            out.append(MARK + "$")
            braces += nxt == "{"
            i = j
            continue
        if c == "}" and braces:
            braces -= 1
        out.append(c)
        i += 1
    return "".join(out), subs


def prepare_main(text: str) -> tuple[str, list[str]]:
    """El prepare() anterior a SE-488 R3, tal cual: es la lectura que ya estaba en main.

    No se corrige ni se refactoriza: garantiza que todo lo que aquella bloqueaba se siga
    bloqueando (tests/python/test_merge_path_guard_invariant.py)."""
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
            dec, i = _ansi_c(text, i + 2)
            out.append("'" + dec.replace("'", "'\\''") + "'")
            continue
        if c == "$" and state is None and nxt == '"':
            i += 1  # $"…" es "…"
            continue
        if (c == "$" or (c in "<>" and state is None)) and nxt == "(":
            inner, i = _paren(text, i + 2)
            subs.append(inner)
            out.append(SUBST)
            continue
        if c == "`":
            inner, i = _backtick(text, i + 1)
            subs.append(inner)
            out.append(SUBST)
            continue
        if c == "$" and (nxt == "{" or nxt.isalnum() or (nxt and nxt in "_@*#?$!-")):
            out.append(MARK + "$")
            i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out), subs


def tokenize(text: str, commenters: str = "") -> list[str]:
    lex = shlex.shlex(text, posix=True, punctuation_chars=PUNCT)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = commenters  # vacío: los comentarios ya los quitó prepare()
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
                skip_next = True  # fichero de la redirección o delimitador del heredoc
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
    return re.sub(r"[\"'\\\x01]", "", text)


class Analyzer:
    def __init__(self, protect: bool = True, as_main: bool = False) -> None:
        self.protect = protect  # lectura de los # (ver prepare)
        self.as_main = as_main  # lectura anterior a R3 (ver prepare_main)
        self.stdin_shell = False
        # Ejecución a ciegas (HOLD r1 P1-1/P1-2): la orden sale de una variable o de
        # la salida de una sustitución. Se guardan los valores visibles en la orden
        # (asignaciones, here-strings, printf -v), los textos de las sustituciones y
        # los argumentos de cada ejecución a ciegas; se juzgan al final (finish).
        self.assigned: list[str] = []
        self.ifs: list[str] = []
        self.subs_all: list[str] = []
        self.opaque: list[list[str]] = []
        # HOLD r1b P1-1: gh con el subcomando en una expansión (``gh $d``, ``gh "$@"``):
        # se guarda lo que va detrás para juzgar ``gh <valor> <resto>`` en finish().
        self.gh_opaque: list[list[str]] = []
        # HOLD pr1706-r1b P1-1: gh api con una expansión en los argumentos (``gh api $M`` con
        # M='-XPUT …/merge'): se guardan los argumentos para juzgar ``gh api`` con cada valor.
        self.api_opaque: list[list[str]] = []
        self.text = ""
        self.xargs: dict | None = None

    def check(self, text: str, depth: int = 0) -> None:
        if depth > MAX_DEPTH:
            raise Blocked("anidamiento de shells demasiado profundo para inspeccionarlo")
        try:
            if self.as_main:
                prepared, subs = prepare_main(text)
                toks = tokenize(prepared, "#")
            else:
                prepared, subs = prepare(text, self.protect)
                toks = tokenize(prepared)
        except ValueError:
            if self.as_main:
                self.text_check(text, "orden no tokenizable")
                return
            # Comillas sin cerrar: no hay tokenizado fiable; se juzga el texto plano.
            # La barra final de un comentario no continúa la línea y aquí no se sabe
            # dónde hay comentarios: se juzga todo unido, todo cortado y cortando solo
            # las líneas con un posible comentario.
            cortada = re.sub(r"(?<!\\)\\+\r?\n", "\n", text)
            for lectura in dict.fromkeys((text, cortada, cut_comment_backslashes(text))):
                self.text_check(lectura, "orden no tokenizable")
            return
        self.subs_all.extend(subs)
        self.collect_values(toks, depth)
        for sub in subs:
            self.check(sub, depth + 1)
        for seg in segments(toks):
            self.check_words(seg, depth)

    def collect_values(self, toks: list[str], depth: int = 0) -> None:
        for k, t in enumerate(toks):
            m = ASSIGN_RE.match(t)
            if m:
                value = t[m.end():]
                var = t[:m.end()].rstrip("+=")
                if EXEC_VARS.match(var) and value and not unresolved(value):
                    # HOLD r5 P1-2: GIT_PAGER='gh pr merge 1' git log ejecuta el valor.
                    self.exec_value(value, depth, f"orden en la variable {var}")
                if value == "" and k + 1 < len(toks) and toks[k + 1] == "(":
                    # d=(pr merge 1): el valor es la lista hasta el paréntesis.
                    items = []
                    for x in toks[k + 2:]:
                        if x == ")" or (is_punct(x) and ")" in x):
                            break
                        items.append(x)
                    value = " ".join(items)
                self.assigned.append(value)
                if t.startswith("IFS"):
                    self.ifs.append(value)
            elif t == "<<<" and k + 1 < len(toks):
                self.assigned.append(toks[k + 1])

    def finish(self) -> None:
        """Juzga las ejecuciones a ciegas con los valores que la orden deja ver."""
        if not self.opaque and not self.gh_opaque and not self.api_opaque:
            return
        # Los valores también se juntan: ``a='gh pr mer'; b='ge 1'; $a$b``.
        joined = ["".join(self.assigned)] if len(self.assigned) > 1 else []
        texts = self.assigned + joined + self.subs_all
        why = "orden construida en una variable o en la salida de una sustitución"
        for v in list(texts):
            self.text_check(v, why)
            for sep in self.ifs:
                if sep and not unresolved(sep):
                    self.text_check(re.sub("[%s]" % re.escape(sep), " ", v), why)
        if self.ifs and any(OPAQUE_KEYS.search(plain(v)) for v in texts):
            raise Blocked(f"IFS cambiado y {why} con texto de fusión o aprobación (fail-closed)")
        for v in self.assigned + joined:
            for extra in list(self.opaque):
                try:
                    self.check(" ".join([v] + extra), 1)
                except Blocked as exc:
                    raise Blocked(f"{why}: {exc}") from None
        self.finish_gh()
        self.finish_api()

    def finish_api(self) -> None:
        """HOLD pr1706-r1b P1-1: ``gh api $M`` se juzga con cada valor visible en lugar de la
        expansión y sin comillas, porque la shell la parte en palabras (-XPUT y la ruta)."""
        if not self.api_opaque:
            return
        why = "argumentos de gh api construidos en una variable"
        values = self.assigned + (["".join(self.assigned)] if len(self.assigned) > 1 else [])
        for v in [x for x in values if x and not unresolved(x)]:
            for args in list(self.api_opaque):
                words = [EXPANSION_RE.sub(lambda _m: v, a) if unresolved(a) else shlex.quote(a)
                         for a in args]
                try:
                    self.check(" ".join(["gh", "api"] + words), 1)
                except Blocked as exc:
                    raise Blocked(f"{why}: {exc}") from None

    def finish_gh(self) -> None:
        """HOLD r1b P1-1: ``gh $d`` con d='pr merge 1', ``gh "$@"`` tras ``set --``."""
        if not self.gh_opaque:
            return
        why = "subcomando de gh construido en una variable"
        values = self.assigned + (["".join(self.assigned)] if len(self.assigned) > 1 else [])
        for v in list(values):
            for sep in self.ifs:
                if sep and not unresolved(sep):
                    values.append(re.sub("[%s]" % re.escape(sep), " ", v))
        for v in values:
            for extra in list(self.gh_opaque):
                try:
                    self.check(" ".join(["gh", v] + extra), 1)
                except Blocked as exc:
                    raise Blocked(f"{why}: {exc}") from None
        if OPAQUE_KEYS.search(plain(self.text)):
            raise Blocked(f"{why} sin valor visible y con texto de fusión o aprobación (fail-closed)")

    def text_check(self, text: str, why: str) -> None:
        p = plain(text)
        if gh_pr_merge_in_text(p):
            raise Blocked(f"fusión o aprobación de PR en texto ejecutable ({why})")
        for rx in TEXT_RULES:
            if rx.search(p):
                raise Blocked(f"fusión o aprobación de PR en texto ejecutable ({why})")
        if GQL_REVIEW.search(p) and APPROVE_WORD.search(p):
            raise Blocked(f"aprobación de PR por GraphQL en texto ejecutable ({why})")

    def exec_value(self, value: str, depth: int, why: str) -> None:
        """Un valor que otra orden ejecuta como orden de shell: se juzga como tal."""
        self.text_check(value, why)
        try:
            self.check(value[1:] if value.startswith("!") else value, depth + 1)
        except Blocked as exc:
            raise Blocked(f"{why}: {exc}") from None

    def git(self, args: list[str], depth: int) -> None:
        """HOLD r5 P1-2: ``git -c alias.x='!gh pr merge 1' x``, ``-c core.pager=…``."""
        aliases: dict[str, str] = {}
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--" or not a.startswith("-"):
                break
            pair = None
            if a in ("-c", "--config-env"):
                pair = args[i + 1] if i + 1 < len(args) else ""
                i += 2
            elif a.startswith("-c") and not a.startswith("--"):
                pair, i = a[2:], i + 1
            elif a.startswith("--config-env="):
                pair, i = a.split("=", 1)[1], i + 1
            elif "=" not in a and a in GIT_VALUE_OPTS:
                i += 2
                continue
            else:
                i += 1
                continue
            key, _, value = pair.partition("=")
            self.git_setting(key, value, depth, "git -c", a.startswith("--config-env"))
            if key.lower().startswith("alias."):
                aliases[key[6:].lower()] = value
        if i < len(args) and args[i] == "config":
            self.git_config(args[i + 1:], depth)
        elif i < len(args) and args[i].lower() in aliases:
            # HOLD pr1706-r2 P1-2: el alias con los argumentos reales que recibe.
            self.git_alias(aliases[args[i].lower()], args[i + 1:], depth,
                           f"git -c alias.{args[i]}")

    def git_setting(self, key: str, value: str, depth: int, how: str, hidden: bool = False) -> None:
        """Una clave de configuración de git con su valor: si git ejecuta el valor, se juzga."""
        if unresolved(key):
            raise Blocked(f"{how} con la clave construida con una expansión (fail-closed)")
        self.text_check(value, f"{how} {key}")
        if not GIT_EXEC_KEYS.match(key):
            return
        is_alias = key.lower().startswith("alias.")
        # HOLD pr1706-r1b P2-2: en un alias de shell, $1, "$@"… son los argumentos del alias y
        # se juzgan sustituidos por testigos; cualquier otra expansión sigue sin verse.
        rest = POS_PARAM.sub("", value) if is_alias and value.startswith("!") else value
        if hidden or unresolved(value) or "$" in rest or "`" in value:
            raise Blocked(f"{how} {key} ejecuta un valor que no se ve (fail-closed)")
        if is_alias:
            bodies = [value]
            if rest != value:
                bodies = []
                for w in POS_WITNESSES:
                    sub = lambda _m, w=w: w  # noqa: E731
                    bodies.append(POS_PARAM.sub(sub, value))
                    bodies.append(POS_PARAM.sub(sub, POS_QUOTED.sub(sub, value)))
            for body in bodies:
                for extra in ALIAS_ARGS:
                    self.git_alias(value, [], depth, f"{how} {key}", extra, body)
        else:
            self.exec_value(value, depth, f"{how} {key}")

    def git_alias(self, value: str, rest: list[str], depth: int, why: str, extra: str = "",
                  body: str | None = None) -> None:
        """Un alias de git invocado con ``rest`` y ``extra`` (argumentos que no se ven).
        ``body`` es el alias con los posicionales sustituidos por testigos: se juzga como
        orden, pero su texto no cuenta como texto ejecutable (HOLD pr1706-r1b P2-2)."""
        shown = " " + shlex.join(rest) if rest else ""
        tail = shown + extra
        if body is not None:
            self.text_check(value, why)
            try:
                self.check(body[1:] + tail, depth + 1)
            except Blocked as exc:
                raise Blocked(f"{why}: {exc}") from None
            return
        if value.startswith("!"):
            # HOLD pr1706-r3 P1-2: el texto de los testigos no cuenta como texto ejecutable
            # (`!echo` con «gh pr merge 1» de argumento no fusiona); la orden sí se juzga.
            self.text_check(value + shown, why)
            try:
                self.check(value[1:] + tail, depth + 1)
            except Blocked as exc:
                raise Blocked(f"{why}: {exc}") from None
            return
        try:
            self.check("git " + value + tail, depth + 1)  # alias de git: otra orden de git
        except Blocked as exc:
            raise Blocked(f"{why}: {exc}") from None

    def git_config(self, args: list[str], depth: int) -> None:
        """HOLD pr1706-r1 P1-1: ``git config [set] [opciones] <clave> <valor>`` persiste una
        clave que ejecuta (alias con !, core.pager…); la orden que la dispara llega después."""
        pos: list[str] = []
        reads = False
        unknown = ""
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                pos.extend(args[i + 1:])
                break
            keys = pos[1:] if pos and pos[0] in GIT_CONFIG_SUBCMDS else pos
            if len(keys) == 1:
                # HOLD pr1706-r2 P1-1: lo que sigue a la clave es su valor, aunque empiece por «-».
                pos.append(a)
                i += 1
                continue
            if a.startswith("-") and len(a) > 1:
                if keys and not unknown and a.split("=", 1)[0] not in GIT_CONFIG_OPTS:
                    unknown = a
                if a in GIT_CONFIG_READ_OPTS:
                    reads = True
                if "=" not in a and a in GIT_CONFIG_VALUE_OPTS:
                    i += 2
                    continue
                i += 1
                continue
            pos.append(a)
            i += 1
        if pos and pos[0] in GIT_CONFIG_SUBCMDS:
            if pos[0] != "set":
                return
            pos = pos[1:]
        elif reads:
            return
        if unknown:
            raise Blocked(f"git config con una opción desconocida detrás de la clave: {unknown} (fail-closed)")
        if len(pos) < 2:
            return
        self.git_setting(pos[0], pos[1], depth, "git config")
        # Una opción con valor que no conocemos desplazaría la clave: cualquier par
        # <clave que ejecuta> <valor> entre los posicionales se juzga también.
        for k in range(1, len(pos) - 1):
            if GIT_EXEC_KEYS.match(pos[k]):
                self.git_setting(pos[k], pos[k + 1], depth, "git config")

    def check_words(self, words: list[str], depth: int) -> None:
        if depth > MAX_DEPTH:
            raise Blocked("anidamiento de órdenes demasiado profundo para inspeccionarlo")
        self.xargs = None
        words = self.unwrap(words, depth)
        xargs, self.xargs = self.xargs, None
        if not words:
            return
        argv0 = words[0]
        name = os.path.basename(argv0) if "/" in argv0 else argv0
        args = words[1:]
        if xargs is not None:
            self.xargs_guard(name, args, xargs)
        if name == "set":
            # set -- pr merge 1: los posicionales son un valor visible ("$@").
            self.assigned.append(" ".join(a for a in args if not a.startswith(("-", "+"))))
        if name in ("parallel", "sem"):
            self.parallel(args, depth)
            return
        if name == "printf" and "-v" in args:
            j = args.index("-v")
            self.assigned.append(" ".join(args[j + 2:]))
        if unresolved(argv0):
            # Nombre de orden desconocido: puede ser gh, curl o un envoltorio. Si
            # además la orden entera viene de una variable, se juzga en finish().
            self.opaque.append(args)
            self.gh(args, depth, closed=False)
            self.http_client("curl", args)
            self.check_words(args, depth + 1)
            return
        if name in SHELLS:
            self.shell(args, depth)
            return
        if name == "eval":
            self.check(" ".join(args), depth + 1)
            return
        if name in ("source", "."):
            self.stdin_shell = True
            return
        if name in ("at", "batch"):
            if "<<<" in args:
                j = args.index("<<<")
                if j + 1 < len(args):
                    self.check(args[j + 1], depth + 1)
            else:
                self.stdin_shell = True
            return
        if INTERP_RE.match(name):
            code = " ".join(args)
            self.text_check(code, f"código de {name}")
            # HOLD r5 P2-1: la orden en forma de lista (['gh','pr','merge','1']).
            # HOLD pr1706-r1 P2-1: también concatenada o desempaquetada (['gh']+[…], *[…]).
            self.text_check(re.sub(r"[,\[\](){}+*]", " ", code), f"orden en lista en código de {name}")
            return
        if name == "git":
            self.git(args, depth)
            return
        if name in TEXT_RUNNERS:
            # HOLD r5 P2-2: recetas de make y órdenes de editor (-c, +): se juzga su texto.
            self.text_check(" ".join(args), f"texto ejecutable de {name}")
            if name in ("make", "gmake", "bmake") and any(
                    a in ("-", "/dev/stdin") or a in ("-f-", "--file=-", "--makefile=-")
                    for a in args):
                self.stdin_shell = True
            return
        if name in ("ssh", "autossh"):
            rest = self.ssh_command(args)
            if rest:
                self.check(" ".join(rest), depth + 1)
            return
        if name in MUX:
            for a in args:
                if not a.startswith("-"):
                    self.check(a, depth + 1)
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
        if name in HTTP_CLIENTS:
            self.http_client(name, args)
            return
        if name == "gh":
            self.gh(args, depth)

    def xargs_guard(self, name: str, args: list[str], xargs: dict) -> None:
        """HOLD r1 P1-3: xargs añade argumentos que el texto no deja ver."""
        here = None
        if "<<<" in args:
            # HOLD r1b P1-2: el here-string es la entrada de xargs, no un argumento.
            j = args.index("<<<")
            here = args[j + 1] if j + 1 < len(args) else ""
            args = args[:j]
            self.check(" ".join([name] + args + [here]), 1)
        if unresolved(name):
            raise Blocked("xargs con la orden construida con una expansión (fail-closed)")
        rep = xargs.get("replace")
        # HOLD r2 P2-2: en gh el marcador solo cuenta en una posición juzgada (abajo); xargs -I
        # sustituye cada línea como UN argumento, así que detrás de un verbo resuelto no lo cambia.
        if rep and any(rep in a for a in args) and (name in HTTP_CLIENTS or name in SHELLS):
            raise Blocked(f"xargs con marcador {rep} metido en {name}: no se puede inspeccionar (fail-closed)")

        def marked(tok: str | None) -> bool:
            return bool(rep) and tok is not None and rep in tok
        if name in HTTP_CLIENTS:
            raise Blocked(f"xargs entrega a {name} argumentos que no se ven (método, URL): fail-closed")
        if name in SHELLS and name != "fish":
            # bash -n (noexec, opción antes del guion) solo comprueba la sintaxis.
            for a in args:
                if not a.startswith("-") or a.startswith("--"):
                    break
                if "n" in a[1:] and "c" not in a[1:]:
                    return
        if name in SHELLS:
            # HOLD r1b P1-3: con -c y sin guion literal detrás, xargs pone el guion.
            script = None
            for k, a in enumerate(args):
                if a.startswith("-") and not a.startswith("--") and "c" in a[1:]:
                    script = args[k + 1] if k + 1 < len(args) else None
                    break
            if script is None or unresolved(script):
                raise Blocked("xargs entrega a una shell un guion que no se ve (fail-closed)")
        if name != "gh":
            return
        pos = self.gh_positionals(args)
        top = pos[0][1] if pos else None
        if top is None or top in ("api", "alias") or unresolved(top) or marked(top):
            raise Blocked("xargs completa una orden gh sin subcomando visible o de api/alias (fail-closed)")
        if top == "pr":
            verb = pos[1][1] if len(pos) > 1 else None
            if verb is None or verb in ("review", "merge") or unresolved(verb) or marked(verb):
                raise Blocked("xargs completa gh pr sin verbo visible o con review: no se puede inspeccionar (fail-closed)")

    def parallel(self, args: list[str], depth: int) -> None:
        """HOLD r1b P1-4: GNU parallel (y sem) ejecuta una orden con argumentos de
        ``:::``, de un fichero o de stdin; sin orden, cada entrada ES la orden."""
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                i += 1
                break
            if not a.startswith("-") or a == "-":
                break
            i += 2 if ("=" not in a and a in PARALLEL_VALUE_OPTS) else 1
        head, groups, unseen = [], [], False
        cur = head
        for a in args[i:]:
            if a in (":::", ":::+"):
                cur = []
                groups.append(cur)
            elif a in ("::::", "::::+"):
                unseen = True
                cur = []
            else:
                cur.append(a)
        unseen = unseen or any(o.split("=", 1)[0] in ("-a", "--arg-file") for o in args[:i])
        if not groups and not unseen and not head:
            self.stdin_shell = True  # echo 'orden' | parallel
            return
        for g in groups:
            for v in g:
                if not head:
                    self.check(v, depth + 1)  # la entrada es la orden
                self.text_check(v, "entrada de parallel")
        if not head:
            return
        self.check(" ".join(head), depth + 1)  # parallel pasa la orden a una shell
        name = os.path.basename(head[0])
        if unseen or not groups:
            self.xargs_guard(name, head[1:], {"replace": "{}" if any("{" in h for h in head) else None})
            self.check_words(head, depth + 1)
            return
        combos: list[list[str]] = [[]]
        for g in groups:
            combos = [c + [v] for c in combos for v in g] if g else combos
            if len(combos) > 256:
                if name == "gh" or name in HTTP_CLIENTS or name in SHELLS or unresolved(name):
                    raise Blocked("parallel con demasiadas combinaciones para inspeccionarlas (fail-closed)")
                return
        for combo in combos:
            words, used = [], False
            for h in head:
                def sub(m: re.Match) -> str:
                    nonlocal used
                    used = True
                    n = m.group(1)
                    if n and int(n) - 1 < len(combo):
                        return combo[int(n) - 1]
                    return " ".join(combo)
                words.append(re.sub(r"\{(?:([0-9]+))?[./#%]*/?\.?\}", sub, h))
            if not used:
                words += combo
            if any(re.search(r"\{[^}\s]*\}", w) for w in words) and (
                    name == "gh" or name in HTTP_CLIENTS or name in SHELLS):
                raise Blocked("parallel con marcador que no se puede resolver en "
                              f"{name} (fail-closed)")
            self.check_words(words, depth + 1)
            self.text_check(" ".join(words), "orden de parallel")

    @staticmethod
    def ssh_command(args: list[str]) -> list[str]:
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                i += 1
                break
            if a.startswith("-") and len(a) > 1:
                i += 2 if a in SSH_VALUE else 1
                continue
            break
        return args[i + 1:]  # tras el host

    def run_c(self, name: str, o: str, words: list[str], i: int, depth: int) -> bool:
        """flock/script: -c, -qc, -oc, --command[=]. True si lo ha tratado."""
        cmd = None
        if o in ("-c", "--command"):
            cmd = words[i + 1] if i + 1 < len(words) else ""
        elif o.startswith("--command="):
            cmd = o.split("=", 1)[1]
        elif o.startswith("-") and not o.startswith("--") and "c" in o[1:]:
            tail = o[o.index("c", 1) + 1:]
            cmd = tail if tail else (words[i + 1] if i + 1 < len(words) else "")
        if cmd is None:
            return False
        self.check(cmd, depth + 1)
        return True

    def unwrap(self, words: list[str], depth: int) -> list[str]:
        i = 0
        while i < len(words):
            w = words[i]
            name = os.path.basename(w) if "/" in w else w
            if w in KEYWORDS or ASSIGN_RE.match(w):
                i += 1
                continue
            if name in SU_LIKE:
                rest = self.su(name, words[i + 1:], depth)
                if rest is None:
                    return []
                words, i = rest, 0
                continue
            if name not in WRAPPERS_SIMPLE:
                break
            if name == "command" and i + 1 < len(words) and words[i + 1] in ("-v", "-V"):
                return []  # consulta, no ejecuta
            vopts = VALUE_OPTS.get(name, set())
            if name == "xargs":
                self.xargs = {"replace": None}
            i += 1
            while i < len(words):
                o = words[i]
                if o == "--":
                    i += 1
                    break
                if name == "xargs" and o.startswith("-"):
                    rep = None
                    if o == "-I":
                        rep = words[i + 1] if i + 1 < len(words) else None
                    elif o.startswith("-I"):
                        rep = o[2:]
                    elif o in ("-i", "--replace"):
                        rep = "{}"
                    elif o.startswith("-i") and not o.startswith("--"):
                        rep = o[2:]
                    elif o.startswith("--replace="):
                        rep = o.split("=", 1)[1] or "{}"
                    if rep:
                        self.xargs["replace"] = rep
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
                if name in ("flock", "script") and self.run_c(name, o, words, i, depth):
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
                i += 1  # fichero de bloqueo; las opciones pueden ir detrás
                if i < len(words) and self.run_c(name, words[i], words, i, depth):
                    return []
            elif name == "watch":
                self.check(" ".join(words[i:]), depth + 1)
                return []
        return words[i:]

    def su(self, name: str, args: list[str], depth: int) -> list[str] | None:
        """HOLD pr1706-r1b P2-1: ``su [opciones] [usuario] -c ORDEN`` (también --command,
        --session-command, -lc) ejecuta ORDEN con una shell; ``runuser -u USUARIO [--] ORDEN``
        ejecuta ORDEN directamente (se devuelve para seguir desenvolviendo). Sin orden, la
        shell lee de stdin. getopt permuta: -c puede ir detrás del usuario o de ``--``."""
        for k, o in enumerate(args):
            if o == "--session-command" or o.startswith("--session-command="):
                cmd = o.split("=", 1)[1] if "=" in o else (args[k + 1] if k + 1 < len(args) else "")
                self.check(cmd, depth + 1)
                return None
            if o.startswith("-") and len(o) > 1 and self.run_c(name, o, args, k, depth):
                return None
        if name == "runuser" and any(a in ("-u", "--user") or a.startswith("--user=")
                                     or (a.startswith("-u") and not a.startswith("--"))
                                     for a in args):
            i = 0
            while i < len(args):
                a = args[i]
                if a == "--":
                    return args[i + 1:]
                if not a.startswith("-") or a == "-":
                    return args[i:]
                i += 2 if "=" not in a and a in RUNUSER_VALUE else 1
            return None
        self.stdin_shell = True
        return None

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
            if unresolved(script):
                # HOLD r1 P1-2: bash -c "$(…)" o "$c": se ejecuta la SALIDA o el valor.
                self.opaque.append([])
            self.check(script, depth + 1)
            return
        positional = [a for a in args[i:] if a != "<<<"]
        if positional and unresolved(positional[0]):
            # bash <( … ), bash "$f": el guion es la salida de una sustitución.
            self.opaque.append([])
        if "<<<" in args:
            j = args.index("<<<")
            if j + 1 < len(args):
                self.check(args[j + 1], depth + 1)
            return
        if not positional or positional[0] in ("-", "/dev/stdin", "-s"):
            self.stdin_shell = True

    def gh(self, args: list[str], depth: int = 0, closed: bool = True) -> None:
        pos = self.gh_positionals(args, closed)
        if not pos:
            return
        top = pos[0][1]
        if unresolved(top):
            # El valor puede traer varias palabras (subcomando, verbo y PR).
            self.gh_opaque.append(args[pos[0][0] + 1:])
        # Subcomando desconocido: se juzga como pr y como api a la vez.
        tops = ("pr", "api") if unresolved(top) else (top,)
        for t in tops:
            if t == "pr" and len(pos) > 1:
                verb = pos[1][1]
                if unresolved(verb):
                    raise Blocked("verbo de gh pr construido con una expansión: no se puede inspeccionar (fail-closed)")
                if verb == "merge":
                    raise Blocked("gh pr merge: la fusión solo va por scripts/merge-sprint.sh con grant de la operadora")
                if verb == "review" and self.approves(args[pos[1][0] + 1:]):
                    raise Blocked("gh pr review --approve: no puedes aprobar una PR (autoaprobación)")
            elif t == "api":
                self.api(args[pos[0][0] + 1:])
            elif t == "alias" and len(pos) > 1:
                self.alias(pos[1][1], args[pos[1][0] + 1:], depth)

    def alias(self, sub: str, rest: list[str], depth: int) -> None:
        if unresolved(sub):
            raise Blocked("gh alias con subcomando construido con una expansión (fail-closed)")
        if sub == "import":
            raise Blocked("gh alias import: alias desde fichero, no se pueden inspeccionar (fail-closed)")
        if sub != "set":
            return
        shell = any(a in ("-s", "--shell") for a in rest)
        pp = [a for a in rest if not a.startswith("-") or a == "-"]
        if len(pp) < 2 or pp[1] == "-" or unresolved(pp[1]):
            raise Blocked("gh alias set sin expansión inspeccionable (stdin o expansión, fail-closed)")
        exp = pp[1]
        try:
            if shell or exp.startswith("!"):
                self.check(exp.lstrip("!"), depth + 1)
            else:
                self.check("gh " + exp, depth + 1)
        except Blocked as exc:
            raise Blocked(f"gh alias que reescribe una orden prohibida: {exc}") from None

    @staticmethod
    def gh_positionals(args: list[str], closed: bool = True) -> list[tuple[int, str]]:
        """Posicionales de gh con la zona previa al verbo CERRADA (HOLD r3 P1-1, P1-2).

        Antes del subcomando de gh y del verbo de ``gh pr`` (o de un subcomando sin
        resolver), una opción desconocida puede llevar valor y comerse el token
        siguiente: ``gh pr -$f o/r merge`` con f=R es ``gh pr -R o/r merge``. Ahí solo
        valen las opciones conocidas; cualquier otra (incluida la que tiene el nombre
        en una expansión o el marcador de ``xargs -I``) bloquea. Detrás del verbo no
        cambia nada. ``closed=False`` cuando no se sabe si la orden es gh (``$c …``): ahí
        solo bloquea la opción con el nombre en una expansión (``"$G" pr -$f o/r merge``),
        para no romper ``"$EDITOR" -x f`` (HOLD r4 P1-1).
        """
        out: list[tuple[int, str]] = []
        skip = False
        end = False
        for idx, a in enumerate(args):
            if skip:
                skip = False
                continue
            if end or not a.startswith("-") or a == "-":
                out.append((idx, a))
                continue
            zone = len(out) == 0 or (len(out) == 1 and (out[0][1] == "pr" or unresolved(out[0][1])))
            if a == "--":
                end = True
                continue
            if "=" not in a and a in PR_VALUE_FLAGS:
                skip = True
                continue
            if not zone:
                continue
            if not closed:
                # HOLD r4 P1-1: con la orden sin resolver (``$(echo gh) pr -$f o/r merge``)
                # solo cuenta la opción cuyo NOMBRE está sin resolver: puede llevar valor y
                # comerse el verbo. Las literales (``"$EDITOR" -x f``) siguen sin juzgarse.
                if unresolved(a.lstrip("-").split("=", 1)[0]):
                    raise Blocked(f"opción {a!r} antes del verbo de una orden sin resolver, construida con "
                                  "una expansión: puede llevar valor y ocultar el verbo (fail-closed)")
                continue
            if a.split("=", 1)[0] == "--repo" or (a.startswith("-R") and not a.startswith("--")):
                continue  # --repo=VALOR, -RVALOR
            if a not in GH_PRE_VERB_BOOL:
                raise Blocked(f"opción {a!r} antes del verbo de gh que el analizador no conoce o construida "
                              "con una expansión: puede llevar valor y ocultar el verbo (fail-closed)")
        return out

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
        seen_pr = False
        skip = False
        for a in args:
            if skip:
                skip = False
                continue
            if a.startswith("-") and a != "-":
                if unresolved(a.split("=", 1)[0]):
                    raise Blocked("opción de gh pr review construida con una expansión (fail-closed)")
                if a == "--approve" or a.startswith("--approve="):
                    return not a.lower().endswith("=false")
                if "=" not in a and a in REVIEW_VALUE_FLAGS:
                    skip = True
                    continue
                if not a.startswith("--"):
                    for k, ch in enumerate(a[1:], 1):
                        if ch == "a":
                            return True
                        if ch in "cr":
                            continue
                        if ch in "bFR" and k == len(a) - 1:
                            skip = True  # -cb VALOR
                        break  # -b, -F… llevan valor: el resto es el valor
                continue
            if unresolved(a) and seen_pr:
                raise Blocked("argumento de gh pr review construido con una expansión (fail-closed)")
            seen_pr = True
        return False

    def api(self, args: list[str]) -> None:
        method = None
        fields: list[str] = []
        has_input = False
        positional: list[str] = []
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
            else:
                positional.append(a)
            i += 1
        m = (method or "").upper()
        writes = unresolved(method) or (m not in ("", "GET", "HEAD")) or bool(fields) or has_input
        hidden = [p for p in positional if unresolved(p)]
        if hidden:
            # HOLD pr1706-r1b P1-1: la expansión puede traer método y ruta (M='-XPUT …/merge').
            self.api_opaque.append(list(args))
            # Una expansión delante de un sufijo visible de fusión o reseña ($P/merge) puede
            # traer el método: escritura posible (fail-closed). pulls/$N/merge sigue siendo GET.
            if any(p.startswith(MARK) and EXPANDED_EP_KEYS.search(EXPANSION_RE.sub("", p))
                   for p in hidden):
                writes = True
        if len(positional) > 1 and hidden:
            # HOLD pr1706-r3 P1-1: gh api acepta un solo endpoint; con más posicionales, una
            # expansión es una opción que no se ve (-XPUT, --method=PUT, -fevent=APPROVE): no
            # ocupa el sitio del endpoint y cada ruta visible se juzga como escritura.
            if len(hidden) > 1:
                raise Blocked("gh api con varias expansiones: el endpoint o el método no se ven "
                              "(fail-closed)")
            for endpoint in positional:
                if not unresolved(endpoint):
                    self.api_endpoint(endpoint, True, fields + hidden, has_input)
            return
        self.api_endpoint(positional[0] if positional else "", writes, fields, has_input)

    def api_endpoint(self, endpoint: str, writes: bool, fields: list[str], has_input: bool) -> None:
        low = endpoint.lower()
        is_gql = low in ("graphql", "/graphql") or low.endswith("/graphql")
        if is_gql or (unresolved(endpoint) and writes):
            self.graphql(fields, has_input)
        if not is_gql:
            self.rest(endpoint, writes, fields, has_input)

    @staticmethod
    def graphql(fields: list[str], has_input: bool) -> None:
        if has_input or any(f.startswith("@") or "=@" in f for f in fields):
            raise Blocked("gh api graphql con consulta desde fichero: no se puede inspeccionar (fail-closed)")
        values = {}
        for f in fields:
            k, _, v = f.partition("=")
            if unresolved(k) or (k.lower() in ("query", "mutation") and unresolved(v)):
                raise Blocked("gh api graphql con la consulta en una expansión: no se puede inspeccionar (fail-closed)")
            values[k] = v
        body = " ".join(fields)
        if GQL_MERGE.search(body):
            raise Blocked("gh api graphql: mutación de fusión de PR prohibida fuera de merge-sprint")
        if GQL_REVIEW.search(body):
            if APPROVE_WORD.search(body):
                raise Blocked("gh api graphql: aprobación de PR prohibida (autoaprobación)")
            for var in GQL_EVENT_VAR.findall(body):
                if var not in values or unresolved(values[var]):
                    raise Blocked("gh api graphql: reseña con event en una variable sin valor visible (fail-closed)")

    def rest(self, endpoint: str, writes: bool, fields: list[str], has_input: bool,
             github: bool = True) -> None:
        if not writes:
            return
        if unresolved(endpoint):
            path = re.sub(r"^[a-z]+://[^/]+", "", endpoint, flags=re.I).lstrip("/")
            last = path.rstrip("/").rsplit("/", 1)[-1]
            if (EXPANDED_EP_KEYS.search(EXPANSION_RE.sub("", path)) or path.startswith(MARK)
                    or unresolved(last)):
                raise Blocked("endpoint de escritura construido con una expansión que puede ser una "
                              "fusión, una reseña o una rama base (fail-closed)")
        # HOLD r5 P1-1: curl colapsa /./ y /../ y GitHub decodifica %XX; se juzga la ruta
        # normalizada y, si estaba ofuscada, la escritura se bloquea de todas formas.
        endpoint, obfuscated = normalize_endpoint(endpoint)
        self.rest_rules(endpoint, fields, has_input)
        if obfuscated and github:
            raise Blocked("escritura a la API con la ruta ofuscada (%XX, //, /./ o /../): "
                          "no se puede inspeccionar (fail-closed)")

    @staticmethod
    def rest_rules(endpoint: str, fields: list[str], has_input: bool) -> None:
        if MERGE_EP.search(endpoint):
            raise Blocked("API REST de fusión de PR (pulls/<n>/merge) prohibida fuera de merge-sprint")
        if BRANCH_MERGE_EP.search(endpoint):
            raise Blocked("API REST de fusión de rama (repos/<o>/<r>/merges) prohibida")
        if BASE_REF_EP.search(endpoint):
            raise Blocked("escribir la ref de una rama base por la API (git/refs/heads/<base>) prohibido")
        if REVIEW_EP.search(endpoint):
            if has_input:
                raise Blocked("reseña de PR con cuerpo desde fichero: no se puede inspeccionar (fail-closed)")
            for f in fields:
                k, _, v = f.partition("=")
                if unresolved(k) or (k.lower() == "event" and unresolved(v)):
                    raise Blocked("reseña de PR con event en una expansión: no se puede inspeccionar (fail-closed)")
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
        writes = unresolved(method) or (m not in ("", "GET", "HEAD")) or data
        for u in urls:
            path = re.sub(r"^[a-z]+://[^/]+", "", u, flags=re.I)
            host = re.match(r"^[a-z]+://([^/?#]*)", u, re.I)
            # HOLD pr1706-r1 P2-2: la ruta ofuscada solo bloquea hacia GitHub (o sin host
            # visible); a otros hosts se juzga la ruta normalizada con las mismas reglas.
            github = not host or unresolved(host.group(1)) or "github" in host.group(1).lower()
            if u.lower().rstrip("/").endswith("/graphql") and writes:
                raise Blocked(f"{name} a la API GraphQL de GitHub: no se puede inspeccionar (fail-closed)")
            self.rest(path, writes, [], data, github)


def judge(text: str, protect: bool = True, as_main: bool = False) -> None:
    """Lanza Blocked si la orden puede fusionar o aprobar una PR."""
    an = Analyzer(protect, as_main)
    an.text = text
    an.check(text)
    an.finish()
    if an.stdin_shell:
        if ENCODED_RE.search(plain(text)):
            raise Blocked("texto decodificado hacia una shell: no se puede inspeccionar (fail-closed)")
        an.text_check(text, "shell que lee de stdin, source o at")


def main() -> int:
    raw = sys.stdin.buffer.read()
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode("utf-8", "replace")
    # Con CRLF, un bash de Linux trata el \r como texto y uno que lo ignora (Git Bash con
    # igncr) une las líneas partidas: se juzgan las dos lecturas, cada una entera.
    try:
        # Invariante: primero la lectura de main, sobre la orden sin tocar. Las demás solo
        # pueden añadir bloqueos; ninguna de ellas puede retirar uno de esta.
        judge(text, as_main=True)
        for variante in dict.fromkeys((text, text.replace("\r\n", "\n"))):
            # Proteger un # deja su texto a la vista: si era un comentario, un apóstrofo
            # suyo se traga las líneas siguientes. Se juzgan las dos lecturas.
            for protect in (True, False) if "#" in variante else (True,):
                judge(variante, protect)
    except Blocked as exc:
        print(str(exc))
        return 3
    except RecursionError:
        print("orden demasiado anidada para inspeccionarla (fail-closed)")
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())
