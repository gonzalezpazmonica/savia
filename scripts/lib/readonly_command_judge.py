#!/usr/bin/env python3
"""readonly_command_judge.py — SE-354: en una sesión de solo lectura solo pasan las
consultas de esta lista. Todo lo demás se bloquea.

La línea se trocea con una gramática reducida a propósito: palabras literales,
comillas, `$HOME`/`$PWD`, `; && || | ( )` y redirecciones a /dev/null. Lo que no
cabe en ella (sustituciones, otras variables, `$'…'`, llaves, `&`, heredocs…) no
se interpreta: bloquea. Después, cada orden tiene que estar en la lista con
opciones conocidas.

Añadir una consulta: una entrada aquí, su caso en
tests/test-se354-solo-lectura-por-orden.bats y PR con revisión humana.

Uso:    readonly_command_judge.py   (la orden llega por stdin)
Salida: 0 = todo son consultas, y stdout es exactamente el testigo CONSULTA;
        3 = orden u opción fuera de la lista; 4 = no se puede analizar (motivo en
        stdout). Cualquier otro código, o 0 sin el testigo, también bloquea: un
        fichero vacío o cortado sale con 0 sin haber juzgado nada.
"""
import re
import sys


class Denied(Exception):
    code = 3


class Unreadable(Denied):
    code = 4


# ── Troceado ─────────────────────────────────────────────────────────────────
# Solo existen estas piezas. Si en una posición no encaja ninguna, se bloquea.
VAR = r"\$(?:\{(?:HOME|PWD)\}|(?:HOME|PWD)(?![A-Za-z0-9_]|[^\x00-\x7f]))"
DOLLAR = r"\$(?=[ \t\n%^=:.,/|)\]+~;<>&]|$)"  # un `$` que no expande nada
TOKEN = re.compile(r"""
      (?P<space>[ \t]+)
    | (?P<join>(?<=[ \t])\\\n)
    | (?P<plain>[^\x00-\x20\x7f\\'"$`<>&|;(){}@]+ | @(?:\{[A-Za-z0-9_-]*\})?)
    | '(?P<single>[^'\x00]*)'
    | "(?P<double>[^"\\$`\x00]*(?:(?:\\[^\n\x00]|VAR|DOLLAR|\$(?="))[^"\\$`\x00]*)*)"
    | \\(?P<escaped>[^\n\x00])
    | (?P<var>VAR|DOLLAR)
    | (?P<redir><<<|<<|<>|<&|>>|>&|>\||&>>|&>|<|>)
    | (?P<op>&&|\|\||\|&|[;|()\n])
""".replace("VAR", VAR).replace("DOLLAR", DOLLAR), re.X)
UNQUOTE = re.compile(r'\\([$`"\\])|\$\{?(HOME|PWD)\}?')
SUBSTITUTION = ("sustituciones y variables (salvo $HOME y $PWD). Escribe el valor literal y lanza "
                "cada consulta por separado.")
BRACES = "llaves («{…}»), que agrupan o se expanden. Escribe cada orden y cada argumento."
WHY = {
    "$": SUBSTITUTION, "`": SUBSTITUTION, "{": BRACES, "}": BRACES,
    '"': "comillas sin cerrar o con sustituciones. Escribe el texto literal.",
    "'": "comillas sin cerrar. Escribe la orden completa.",
    "&": "órdenes en segundo plano («&»). Lánzalas una detrás de otra.",
    "\\": "una barra invertida que parte una palabra. Escríbela entera.",
}


def tokens_of(s):
    """[("word", texto, comodín) | ("redir", op) | ("op", op)]"""
    tokens, parts = [], []
    glob = quoted = False
    i = 0

    def flush():
        nonlocal glob, quoted
        if parts:
            tokens.append(("word", "".join(parts), glob))
        parts.clear()
        glob = quoted = False

    while i < len(s):
        if s[i] == "#" and not parts:  # comentario hasta el fin de línea
            end = s.find("\n", i)
            i = len(s) if end < 0 else end
            continue
        m = TOKEN.match(s, i)
        if not m or (m.lastgroup == "join" and parts):
            raise Unreadable(WHY.get(s[i], "caracteres de control. Reescribe la orden como texto normal."))
        kind, i = m.lastgroup, m.end()
        value = m.group(kind)
        if kind == "plain":
            parts.append(value)
            glob = glob or "*" in value or "?" in value or "[" in value
        elif kind in ("single", "double", "escaped", "var"):
            quoted = True
            # Sin comillas, bash parte en palabras y expande el valor de $HOME y $PWD.
            glob = glob or (kind == "var" and value != "$")
            if kind in ("double", "var"):
                value = UNQUOTE.sub(lambda u: u.group(1) or "/" + u.group(2), value)
            parts.append(value)
        else:
            if value == "(" and s[i:i + 1] == "(":  # aritmética: las comillas simples no protegen
                raise Unreadable("«((», que ejecuta sustituciones entre comillas. Separa los paréntesis: «( (».")
            # `&>` no admite descriptor: el número de delante es un argumento.
            if kind == "redir" and value[0] != "&" and not quoted and "".join(parts).isdigit():
                if not re.fullmatch(r"[0-9]{1,3}", "".join(parts)):  # según el valor, bash lo toma o no
                    raise Unreadable("un número pegado a una redirección que puede no ser un descriptor. "
                                     "Sepáralo con un espacio o entrecomíllalo.")
                parts.clear()  # descriptor: `2>`
            flush()
            if kind in ("redir", "op"):
                tokens.append((kind, value))
    flush()
    return tokens


# ── Lista de consultas ───────────────────────────────────────────────────────
# Ninguna de sus opciones escribe ficheros ni ejecuta programas.
ANY_OPTION = set("""ls cat head tail wc grep egrep fgrep cut tr nl paste comm rev tac column diff
    cmp stat du df basename dirname realpath readlink pwd cd echo sleep true false : which type jq
    whoami id uname ps sha256sum sha1sum md5sum od""".split())


class Options:
    """Opciones de consulta conocidas. `short`: letras sin valor; `valued`: letras cuyo
    valor puede ir pegado; `long`: largas, exactas (sin abreviar); `alone`: regex de las
    opciones que solo valen escritas así, sin agrupar."""

    def __init__(self, short="", long="", valued="", alone=r"(?!)"):
        self.short, self.valued, self.long = set(short), set(valued), set(long.split())
        self.alone = re.compile(alone)

    def check(self, label, args):
        for word in args:
            a = word[1]
            if not a.startswith("-") or a in ("-", "--") or self.alone.fullmatch(a):
                continue
            if a.startswith("--"):
                known = a[2:].partition("=")[0] in self.long
            else:
                known = True
                for c in a[1:]:
                    if c in self.valued:
                        break
                    known = known and c in self.short
            if not known:
                raise Denied("la opción «%s» de «%s» no es de consulta conocida. Usa la orden sin ella."
                             % (a[:60], label))


DIGITS = "0123456789"
HISTORY = Options(
    short="pusbwaiEFPRz" + DIGITS, valued="nUSGLMCl",
    long="""oneline stat numstat shortstat dirstat name-only name-status graph all decorate
    no-decorate format pretty abbrev abbrev-commit no-abbrev-commit date relative-date since until
    after before author committer grep invert-grep regexp-ignore-case all-match extended-regexp
    fixed-strings follow reverse no-merges merges first-parent max-count skip cached staged no-index
    check summary patch no-patch unified ignore-all-space ignore-space-change ignore-blank-lines
    color no-color word-diff color-words diff-filter merge-base left-right cherry-pick cherry-mark
    count no-ext-diff no-textconv find-renames exit-code quiet branches tags remotes relative
    include-untracked""")
GIT = {
    "status": Options("sbvz", "short branch porcelain untracked-files ignored long verbose", "u"),
    "log": HISTORY, "diff": HISTORY, "show": HISTORY,
    "rev-parse": Options("q", """show-toplevel abbrev-ref short verify is-inside-work-tree git-dir
        git-common-dir show-prefix quiet symbolic-full-name"""),
    "rev-list": Options(DIGITS, "count left-right max-count all no-merges merges first-parent since until objects", "n"),
    "ls-files": Options("modcsziukt", "others modified deleted exclude-standard cached ignored stage error-unmatch", "x"),
    "ls-tree": Options("rdtlz", "name-only long"),
    "blame": Options("ewslbp", "line-porcelain porcelain date", "LMC"),
    "describe": Options("", "tags always abbrev long dirty match contains all"),
    "merge-base": Options("a", "is-ancestor fork-point octopus all independent"),
    "cat-file": Options("ptse"),
    "for-each-ref": Options("", "format sort count contains merged no-merged points-at"),
    "show-ref": Options("qd", "heads tags verify quiet head hash"),
    "check-ignore": Options("vqn", "no-index verbose quiet non-matching"),
    "shortlog": Options("sne", "all since until summary numbered email no-merges"),
    "grep": Options("nilcwvEFPhHIoqz" + DIGITS, """cached untracked line-number count
        files-with-matches name-only ignore-case word-regexp no-color color heading break""", "eABCf"),
}
# Solo sus formas de listado.
GIT_FORMS = {
    "stash": {"list": HISTORY, "show": HISTORY},
    "worktree": {"list": Options("vz", "porcelain verbose")},
}
BRANCH = Options("arvl", """list all remotes verbose show-current contains merged no-merged points-at
    sort format color no-color""")
TAG = Options("ln" + DIGITS, "list contains merged no-merged points-at sort format column")
TAKES_NAME = ("--contains", "--merged", "--no-merged", "--points-at")
CONFIG_SCOPE = {"--global", "--local", "--system", "--worktree", "--show-origin", "--show-scope", "-z"}
CONFIG_READ = {"--get", "--get-all", "--get-regexp", "--list", "-l"}

GH_FLAGS = "--repo -R --json --jq -q --template --help"
GH_LIST = GH_FLAGS + " --limit -L --state -s --author -A --assignee -a --label -l --search -S"
GH = {
    "pr view": GH_FLAGS + " --comments -c",
    "pr list": GH_LIST + " --base -B --head -H --draft",
    "pr diff": GH_FLAGS + " --name-only --patch --color",
    "pr checks": GH_FLAGS + " --required --watch",
    "pr status": GH_FLAGS + " --conflict-status -c",
    "issue view": GH_FLAGS + " --comments -c",
    "issue list": GH_LIST,
    "issue status": GH_FLAGS,
    "run list": GH_FLAGS + " --limit -L --branch -b --workflow --status -s --event --commit -c --user -u --all",
    "run view": GH_FLAGS + " --log --log-failed --job -j --verbose -v --exit-status --attempt -a",
    "release list": GH_FLAGS + " --limit -L",
    "release view": GH_FLAGS,
    "workflow list": GH_FLAGS + " --limit -L --all -a",
    "workflow view": GH_FLAGS + " --yaml --ref",
    "repo view": GH_FLAGS + " --branch -b",
    "repo list": GH_FLAGS + " --limit -L",
    "label list": GH_FLAGS + " --limit -L --search -S",
    "auth status": "--hostname -h",
}
for kind in ("prs", "issues", "repos", "code", "commits"):
    GH["search " + kind] = GH_LIST + " --owner --match --language"

SIMPLE = {
    "sort": Options("nrukthVfbscCMgdizm", """numeric-sort reverse unique key field-separator
        human-numeric-sort version-sort ignore-case check ignore-leading-blanks stable""", "kt"),
    "rg": Options("nilcvwxsSFqoHINLUPau.0" + DIGITS, """line-number no-line-number ignore-case smart-case
        case-sensitive files-with-matches files-without-match count count-matches invert-match word-regexp
        fixed-strings glob iglob type type-not type-list hidden no-ignore files after-context
        before-context context max-count max-depth only-matching with-filename no-filename no-heading
        heading multiline pcre2 sort sortr json stats color column vimgrep trim replace regexp file""",
                  "eEfgtTABCmMjrd"),
    # tree no toma el valor pegado: en «-Lo 2 F» lee «o» y escribe en F.
    "tree": Options("adfhsDpugiNFC", "dirsfirst noreport gitignore prune", alone=r"-L[0-9]*|-I|-P"),
    "file": Options("bihL", "brief mime mime-type mime-encoding dereference"),
}
FIND = set("""-name -iname -path -ipath -type -maxdepth -mindepth -size -mtime -mmin -ctime -cmin
    -atime -amin -newer -user -group -perm -empty -print -print0 -printf -not -o -a -and -or -prune
    -regex -iregex -regextype -lname -links -readable -writable -executable -quit -ls -follow -xdev
    -mount -daystart -L -H -P""".split())
TEST = set("-e -f -d -s -r -w -x -L -h -z -n -eq -ne -lt -le -gt -ge -a -o".split())
VERSION_ONLY = set("python3 python node npm bash bats jq git gh rg".split())
CHECKED = set(SIMPLE) | {"git", "gh", "find", "sed", "uniq", "date", "test", "["}
SED_PRINT = re.compile(r"(?:(?:\d+|\$)(?:,(?:\d+|\$))?p;?)+")
READ_SCRIPT = "Lee el guion con cat o sed -n."
HINTS = {
    "awk": "Usa grep, cut o sed -n 'N,Mp'.",
    "xargs": "Usa grep -r o rg, que recorren varios ficheros.",
    "python": "Usa jq para JSON y grep para texto.",
    "python3": "Usa jq para JSON y grep para texto.",
    "bash": READ_SCRIPT,
    "sh": READ_SCRIPT,
    "curl": "Usa gh pr view, gh issue view o gh run view.",
}
GENERIC = "Usa ls, cat, grep, rg, find, git status/log/diff/show o gh pr view; lo que modifica no cabe en esta sesión."


def outside(segment, hint=GENERIC):
    return Denied("«%s» no está en la lista de consultas. %s" % (segment[:120], hint))


def no_glob(label, args):
    """Un comodín que puede expandirse a una opción esconde lo que se ejecuta."""
    for _, text, glob in args:
        if glob and text[0] in "-*?[":
            raise Denied("el comodín «%s» de «%s» puede convertirse en una opción. Ponlo entre comillas "
                         "o antepón la carpeta (./*)." % (text[:60], label))


def fixed_count(label, args):
    """Donde un argumento de más cambia lo que se hace, nada que bash expanda."""
    for _, text, glob in args:
        if glob:
            raise Denied("«%s» en «%s» puede expandirse a varios argumentos. Escribe el valor literal entre "
                         "comillas." % (text[:60], label))


def git(args, segment):
    words = [w[1] for w in args]
    k = 0
    while words[k:] and words[k] in ("-C", "--no-pager", "-P", "--no-optional-locks"):
        if words[k] == "-C":
            fixed_count("git -C", args[k + 1:k + 2])
            k += 1
        k += 1
    if not words[k:]:
        raise outside(segment)
    sub, rest, tail = words[k], args[k + 1:], words[k + 1:]
    label = "git " + sub
    if sub in ("--version", "version") and not tail:
        return
    if sub in GIT:
        return GIT[sub].check(label, rest)
    if sub in GIT_FORMS and tail and tail[0] in GIT_FORMS[sub]:
        return GIT_FORMS[sub][tail[0]].check(label, rest[1:])
    if sub == "reflog" and not {"expire", "delete", "drop", "write"} & set(tail):
        fixed_count(label, rest)
        return HISTORY.check(label, rest)
    # Sin «=», --sort y --format se tragan el argumento siguiente, aunque sea --list.
    if sub in ("branch", "tag") and not {"--sort", "--format"} & set(tail):
        (BRANCH if sub == "branch" else TAG).check(label, rest)
        listing = any(a in ("--list", "-l") or (sub == "tag" and re.fullmatch(r"-n\d*", a)) for a in tail)
        if listing or all(a.startswith("-") or (j and tail[j - 1] in TAKES_NAME) for j, a in enumerate(tail)):
            return
    if sub == "remote" and (tail in ([], ["-v"]) or (
            len(tail) == 2 and tail[0] in ("get-url", "show") and re.fullmatch(r"[\w.][\w.-]*", tail[1]))):
        return
    if sub == "config":
        # git config deja de leer opciones en el primer nombre: el modo va delante.
        mode = [a for a in tail if a not in CONFIG_SCOPE]
        if mode and mode[0] in CONFIG_READ and all(a in CONFIG_READ or not a.startswith("-") for a in mode):
            return
    raise outside(segment, "De git solo pasan sus formas de consulta (status, log, diff, show, blame, "
                           "branch, config --get…). Usa una de ellas.")


def gh(args, segment):
    words = [w[1] for w in args]
    if words == ["--version"]:
        return
    name = " ".join(words[:2])
    if name not in GH:
        raise outside(segment, "De gh solo pasan sus consultas (pr, issue, run, release, repo view/list…). "
                               "Usa una de ellas.")
    allowed = set(GH[name].split())
    for a in words[2:]:
        if a.startswith("-") and not (a.partition("=")[0] in allowed or re.fullmatch(r"-L\d+", a)):
            raise Denied("la opción «%s» de «gh %s» no es de consulta conocida. Usa la orden sin ella, "
                         "con cada opción por separado." % (a[:60], name))


def judge_order(words):
    """Una orden simple: [("word", texto, comodín), …]."""
    name, args = words[0][1], words[1:]
    texts = [w[1] for w in args]
    segment = " ".join(w[1] for w in words)
    if (texts == ["--version"] and name in VERSION_ONLY) or name in ANY_OPTION:
        return
    if name not in CHECKED:
        raise outside(segment, HINTS.get(name, GENERIC))
    no_glob(name, args)
    if name in SIMPLE:
        SIMPLE[name].check(name, args)
    elif name == "git":
        git(args, segment)
    elif name == "gh":
        gh(args, segment)
    elif name == "find":
        for a in texts:
            if a.startswith("-") and a not in FIND and not a[1:].isdigit():
                raise Denied("«%s» de «find» no es de consulta. Usa find solo para listar (-name, -type, "
                             "-maxdepth…)." % a[:60])
    elif name in ("test", "["):
        for a in texts:
            if a.startswith("-") and a not in TEST:
                raise Denied("el operador «%s» de «%s» no está en la lista. Usa -f, -d, -e, -n o -z."
                             % (a[:60], name))
    elif name == "sed":
        if not (len(texts) >= 2 and texts[0] == "-n" and SED_PRINT.fullmatch(texts[1])
                and not any(a.startswith("-") for a in texts[2:])):
            raise outside(segment, "De sed solo pasa imprimir líneas. Usa sed -n 'N,Mp' fichero.")
    elif name == "uniq":
        fixed_count(name, args)
        Options("cdui").check(name, args)
        if "--" in texts or len([a for a in texts if a == "-" or not a.startswith("-")]) > 1:
            raise outside(segment, "El segundo fichero de uniq es de salida. Usa uniq con uno solo.")
    else:  # date
        fixed_count(name, args)
        Options("uRI", "date utc iso-8601 rfc-3339 rfc-email reference", "dIr").check(name, args)
        for j, a in enumerate(texts):
            if not a.startswith(("-", "+")) and not (j and texts[j - 1] in ("-d", "--date", "-r", "--reference")):
                raise outside(segment, "date con un argumento suelto cambia el reloj. Usa date +FORMATO.")


def redirect(op, target):
    """Solo se escribe en /dev/null o en un descriptor. /dev/tcp y /dev/udp abren conexiones."""
    descriptor = re.fullmatch(r"[0-9]{1,3}-?|-", target)  # `\d` admite cifras que bash toma por fichero
    if op == "<<<":
        return
    if op == "<":
        ok = not target.startswith(("/dev/tcp", "/dev/udp"))
    elif op in (">&", "<&"):
        ok = descriptor or (op == ">&" and target == "/dev/null")
    else:
        ok = op not in ("<<", "<>") and target == "/dev/null"
    if not ok:
        raise Denied("la redirección «%s %s» no es de consulta. Usa la orden sin ella y lee la salida; "
                     "solo se puede escribir en /dev/null." % (op, target[:60]))


def judge(command):
    words, pending, orders = [], None, 0
    for token in tokens_of(command) + [("op", ";")]:
        if pending:
            if token[0] != "word":
                raise Unreadable("una redirección sin destino, «<(» o «>(». Usa una tubería.")
            redirect(pending, token[1])
            pending = None
        elif token[0] == "redir":
            pending = token[1]
        elif token[0] == "word":
            words.append(token)
        elif words:
            if token[1] == "(":
                raise Unreadable("definiciones de función. Lanza las órdenes directamente.")
            judge_order(words)
            words, orders = [], orders + 1
    if not orders:
        raise Unreadable("una orden vacía. Escribe la consulta.")


def main():
    try:
        judge(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except Denied as e:
        print(" ".join(str(e).split())[:300])
        return e.code
    print("CONSULTA")  # testigo: el hook no admite un 0 sin él
    return 0


if __name__ == "__main__":
    sys.exit(main())
