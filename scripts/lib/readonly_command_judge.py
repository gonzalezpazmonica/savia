#!/usr/bin/env python3
"""readonly_command_judge.py — SE-354: en una sesión de solo lectura solo pasan las
consultas de esta lista. Todo lo demás se bloquea.

La línea se trocea con una gramática reducida a propósito: palabras literales,
comillas, `$HOME`/`$PWD`, `; && || | ( )`, redirecciones a /dev/null y heredocs sin
expansiones. Lo que no cabe en ella (sustituciones, otras variables, `$'…'`, llaves
de expansión, `&`, `((`…) no se interpreta: bloquea. Después, cada orden tiene que
estar en la lista con opciones conocidas.

Añadir una consulta: una entrada aquí, su caso en
tests/test-se354-solo-lectura-por-orden.bats y PR con revisión humana.

Uso:    readonly_command_judge.py   (la orden llega por stdin)
Salida: 0 = todo son consultas; 3 = orden u opción fuera de la lista; 4 = no se
        puede analizar (motivo en stdout). Cualquier otro código también bloquea.
"""
import re
import sys


class Denied(Exception):
    code = 3


class Unreadable(Denied):
    code = 4


# ── Troceado ─────────────────────────────────────────────────────────────────
# Palabra: ("word", texto, comodín, entre_comillas). Si `comodín`, lleva un * ? [ sin comillas.
PLAIN = re.compile(r"""[^\x00-\x20\x7f\\'"$`<>&|;()*?\[{}]+""")
QUOTED = re.compile(r'[^"$`\\\x00]+')
KNOWN_VAR = re.compile(r"\$(?:\{(HOME|PWD)\}|(HOME|PWD)(?![A-Za-z0-9_]))")
SPECIAL = re.compile(r"""[A-Za-z0-9_{(\[@*#?$!\-'"]""")  # tras `$`: expansión
OPERATOR = re.compile(r"&&|\|\||\|&|;;|[;|()\n]")
REDIRECT = re.compile(r"<<<|<<-|<<|<>|<&|>>|>&|>\||&>>|&>|<|>")
NO_WRITE = "Escribe el valor literal y lanza cada consulta por separado."


def variable(s, i, quoted):
    """s[i] == '$'. Solo `$HOME`, `$PWD` y un `$` que no expande nada."""
    m = KNOWN_VAR.match(s, i)
    if m:
        return "/" + (m.group(1) or m.group(2)), m.end()
    following = s[i + 1:i + 2]
    if following and following != "\\" and (not SPECIAL.match(following) or (quoted and following in "\"'")):
        return "$", i + 1
    if not following:
        return "$", i + 1
    raise Unreadable("sustituciones y variables («$…», salvo $HOME y $PWD). " + NO_WRITE)


def tokens_of(s):
    tokens, parts, heredocs = [], [], []
    word = glob = quoted = False
    i, n = 0, len(s)

    def flush():
        nonlocal word, glob, quoted
        if word:
            text = "".join(parts)
            if heredocs and heredocs[-1]["delim"] is None:
                if "/HOME" in text or "/PWD" in text:
                    raise Unreadable("un delimitador de heredoc con variables. " + NO_WRITE)
                heredocs[-1].update(delim=text, quoted=quoted)
            else:
                tokens.append(("word", text, glob, quoted))
        parts.clear()
        word = glob = quoted = False

    while i < n:
        m = PLAIN.match(s, i)
        if m:
            if not word and m.group(0).startswith("#"):
                end = s.find("\n", i)
                i = n if end < 0 else end
                continue
            parts.append(m.group(0))
            word, i = True, m.end()
            continue
        c = s[i]
        if c in " \t":
            flush()
            i += 1
        elif c == "\\":
            following = s[i + 1:i + 2]
            if following == "\n" and (i == 0 or s[i - 1] in " \t"):
                i += 2  # continuación entre palabras
            elif following in ("", "\n", "\x00"):
                raise Unreadable("una barra invertida que parte una palabra. Escríbela entera.")
            else:
                parts.append(following)
                word = quoted = True
                i += 2
        elif c == "'":
            end = s.find("'", i + 1)
            if end < 0:
                raise Unreadable("comillas sin cerrar. Escribe la orden completa.")
            parts.append(s[i + 1:end])
            word = quoted = True
            i = end + 1
        elif c == '"':
            word = quoted = True
            i += 1
            while True:
                m = QUOTED.match(s, i)
                if m:
                    parts.append(m.group(0))
                    i = m.end()
                d = s[i:i + 1]
                if d == '"':
                    i += 1
                    break
                if d == "$":
                    value, i = variable(s, i, True)
                    parts.append(value)
                elif d == "\\" and s[i + 1:i + 2] not in ("", "\n"):
                    following = s[i + 1]
                    parts.append(following if following in '$`"\\' else "\\" + following)
                    i += 2
                else:
                    raise Unreadable("comillas sin cerrar o con sustituciones. " + NO_WRITE)
        elif c == "$":
            value, i = variable(s, i, False)
            parts.append(value)
            word = True
        elif c in "*?[":
            parts.append(c)
            word = glob = True
            i += 1
        elif c in "{}":
            # `{a,b}` y `{1..3}` crean palabras nuevas; `@{u}` o `stash@{0}` no.
            end = s.find("}", i)
            inner = s[i + 1:end] if c == "{" and end >= 0 else ""
            if "," in inner or ".." in inner or "{" in inner:
                raise Unreadable("llaves que se expanden («{a,b}»). Escribe cada argumento.")
            parts.append(c)
            word, i = True, i + 1
        elif c == "`":
            raise Unreadable("sustituciones con «`…`». " + NO_WRITE)
        elif c == "&" and s[i + 1:i + 2] not in ("&", ">"):
            raise Unreadable("órdenes en segundo plano («&»). Lánzalas una detrás de otra.")
        elif s.startswith("((", i) or s.startswith(("<(", ">("), i):
            raise Unreadable("«((», «<(» y «>(». Usa una tubería o dos órdenes.")
        elif c in "<>" or s.startswith("&>", i):
            text = "".join(parts)
            if word and not quoted and text.startswith("{") and text.endswith("}"):
                raise Unreadable("redirecciones con «{nombre}». Quítalo.")
            if word and not quoted and text.isdigit():
                parts.clear()  # descriptor: `2>`
                word = False
            flush()
            op = REDIRECT.match(s, i).group(0)
            i += len(op)
            if op in ("<<", "<<-"):
                heredocs.append({"delim": None, "strip": op == "<<-", "quoted": False})
            else:
                tokens.append(("redir", op))
        elif OPERATOR.match(s, i):
            flush()
            op = OPERATOR.match(s, i).group(0)
            tokens.append(("op", op))
            i += len(op)
            if op == "\n" and heredocs:
                i = skip_bodies(s, i, heredocs)
        else:
            raise Unreadable("caracteres de control. Reescribe la orden como texto normal.")
    flush()
    if heredocs:
        raise Unreadable("un heredoc sin cuerpo o sin cerrar. Usa un fichero que ya exista.")
    return tokens


def skip_bodies(s, i, heredocs):
    """Los cuerpos son datos. Sin comillas en el delimitador, bash los expande."""
    n = len(s)
    for doc in heredocs:
        while True:
            if i >= n or doc["delim"] is None:
                raise Unreadable("un heredoc sin cerrar. Cierra el delimitador.")
            end = s.find("\n", i)
            end = n if end < 0 else end
            line, i = s[i:end], end + 1
            if (line.lstrip("\t") if doc["strip"] else line) == doc["delim"]:
                break
            if not doc["quoted"] and any(c in line for c in "$`\\"):
                raise Unreadable("un heredoc que expande su texto. Pon el delimitador entre comillas.")
    heredocs.clear()
    return i


# ── Lista de consultas ───────────────────────────────────────────────────────
# Ninguna de sus opciones escribe ficheros ni ejecuta programas.
ANY_OPTION = set("""ls cat head tail wc grep egrep fgrep cut tr nl paste comm rev tac column diff
    cmp stat du df basename dirname realpath readlink pwd cd echo sleep true false : which type jq
    whoami id uname ps sha256sum sha1sum md5sum od""".split())


class Options:
    """Opciones de consulta conocidas. `short`: letras sin valor; `valued`: letras cuyo
    valor puede ir pegado; `long`: largas, exactas (sin abreviar)."""

    def __init__(self, short="", long="", valued=""):
        self.short, self.valued, self.long = set(short), set(valued), set(long.split())

    def check(self, label, args):
        for word in args:
            a = word[1]
            if not a.startswith("-") or a in ("-", "--"):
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
    "count-objects": Options("vH", "verbose human-readable"),
    "name-rev": Options("", "name-only tags refs always"),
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

GH_FLAGS = """--repo -R --json --jq -q --template --help"""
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
    "tree": Options("adfhsDpugiNFC", "dirsfirst noreport gitignore prune", "LIP"),
    "file": Options("bihL", "brief mime mime-type mime-encoding dereference"),
}
FIND = set("""-name -iname -path -ipath -type -maxdepth -mindepth -size -mtime -mmin -ctime -cmin
    -atime -amin -newer -user -group -perm -empty -print -print0 -printf -not -o -a -and -or -prune
    -regex -iregex -regextype -lname -links -readable -writable -executable -quit -ls -follow -xdev
    -mount -daystart -L -H -P""".split())
TEST = set("-e -f -d -s -r -w -x -L -h -z -n -eq -ne -lt -le -gt -ge -a -o".split())
VERSION_ONLY = set("python3 python node npm bash bats jq git gh rg".split())
SED_PRINT = re.compile(r"(?:(?:\d+|\$)(?:,(?:\d+|\$))?p;?)+")
HINTS = {
    "awk": "Usa grep, cut o sed -n 'N,Mp'.",
    "xargs": "Usa grep -r o rg, que recorren varios ficheros.",
    "python": "Usa jq para JSON y grep para texto.",
    "python3": "Usa jq para JSON y grep para texto.",
    "bash": "Lee el guion con cat o sed -n.",
    "sh": "Lee el guion con cat o sed -n.",
    "curl": "Usa gh pr view, gh issue view o gh run view.",
}
GENERIC = "Usa ls, cat, grep, rg, find, git status/log/diff/show o gh pr view; lo que modifica no cabe en esta sesión."


def outside(segment, hint=GENERIC):
    return Denied("«%s» no está en la lista de consultas. %s" % (segment[:120], hint))


def no_glob(label, args):
    """Un comodín que puede expandirse a una opción esconde lo que se ejecuta."""
    for _, text, glob, _ in args:
        if glob and text[0] in "-*?[":
            raise Denied("el comodín «%s» de «%s» puede convertirse en una opción. Ponlo entre comillas "
                         "o antepón la carpeta (./*)." % (text[:60], label))


def git(args, segment):
    words = [w[1] for w in args]
    k = 0
    while words[k:] and words[k] in ("-C", "--no-pager", "-P", "--no-optional-locks"):
        k += 2 if words[k] == "-C" else 1
    if not words[k:]:
        raise outside(segment)
    sub, rest = words[k], args[k + 1:]
    tail = words[k + 1:]
    label = "git " + sub
    if sub in ("--version", "version") and not tail:
        return
    if sub in GIT:
        GIT[sub].check(label, rest)
        return
    if sub in GIT_FORMS and tail and tail[0] in GIT_FORMS[sub]:
        GIT_FORMS[sub][tail[0]].check(label, rest[1:])
        return
    if sub == "reflog" and tail[:1] not in (["expire"], ["delete"], ["drop"], ["write"]):
        HISTORY.check(label, rest)
        return
    if sub in ("branch", "tag"):
        (BRANCH if sub == "branch" else TAG).check(label, rest)
        listing = any(a in ("--list", "-l") or (sub == "tag" and re.fullmatch(r"-n\d*", a)) for a in tail)
        if listing or all(a.startswith("-") or (j and tail[j - 1] in TAKES_NAME) for j, a in enumerate(tail)):
            return
    if sub == "remote" and (tail in ([], ["-v"]) or (
            len(tail) == 2 and tail[0] in ("get-url", "show") and re.fullmatch(r"[\w.][\w.-]*", tail[1]))):
        return
    if sub == "config":
        scope = {"--global", "--local", "--system", "--worktree", "--show-origin", "--show-scope", "-z"}
        mode = [a for a in tail if a.startswith("-") and a not in scope]
        if mode and set(mode) <= {"--get", "--get-all", "--get-regexp", "--list", "-l"}:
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
    """Una orden simple: [("word", texto, comodín, comillas), …]."""
    name, args = words[0][1], words[1:]
    texts = [w[1] for w in args]
    segment = " ".join(w[1] for w in words)
    if texts == ["--version"] and name in VERSION_ONLY or name in ANY_OPTION:
        return
    if name not in ("git", "gh", "find", "sed", "uniq", "date", "test", "[") and name not in SIMPLE:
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
        Options("cdui").check(name, args)
        if len([a for a in texts if not a.startswith("-")]) > 1:
            raise outside(segment, "El segundo fichero de uniq es de salida. Usa uniq con uno solo.")
    elif name == "date":
        Options("uRI", "date utc iso-8601 rfc-3339 rfc-email reference", "dIr").check(name, args)
        for j, a in enumerate(texts):
            if not a.startswith(("-", "+")) and not (j and texts[j - 1] in ("-d", "--date", "-r", "--reference")):
                raise outside(segment, "date con un argumento suelto cambia el reloj. Usa date +FORMATO.")


def redirect(op, target):
    if op in (">", ">>", ">|", "&>", "&>>", "<>"):
        ok = op != "<>" and target == "/dev/null"
    elif op == ">&":
        ok = target == "/dev/null" or re.fullmatch(r"\d+-?|-", target)
    elif op == "<&":
        ok = re.fullmatch(r"\d+-?|-", target)
    else:  # `<` y `<<<`: entrada. /dev/tcp y /dev/udp abren conexiones.
        ok = op == "<<<" or not target.startswith(("/dev/tcp", "/dev/udp"))
    if not ok:
        raise Denied("la redirección «%s %s» no es de consulta. Quítala y lee la salida; solo se puede "
                     "escribir en /dev/null. Usa la orden sin ella." % (op, target[:60]))


def judge(command):
    if "\x00" in command:
        raise Unreadable("un byte nulo. Reescribe la orden como texto normal.")
    words, pending, orders = [], None, 0
    for token in tokens_of(command) + [("op", ";")]:
        if pending:
            if token[0] != "word":
                raise Unreadable("una redirección sin destino. Escribe la orden completa.")
            redirect(pending, token[1])
            pending = None
        elif token[0] == "redir":
            pending = token[1]
        elif token[0] == "word":
            words.append(token)
        else:
            if words and token[1] == "(":
                raise Unreadable("definiciones de función. Lanza las órdenes directamente.")
            if words:
                judge_order(words)
                orders += 1
                words = []
    if not orders:
        raise Unreadable("una orden vacía. Escribe la consulta.")


def main():
    try:
        judge(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except Denied as e:
        print(" ".join(str(e).split())[:300])
        return e.code
    return 0


if __name__ == "__main__":
    sys.exit(main())
