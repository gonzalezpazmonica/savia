#!/usr/bin/env python3
"""readonly_command_judge.py — SE-354: juzga cada orden de una línea de shell por
separado en una sesión de solo lectura. La consulta solo exime a su propia orden.

Usa el analizador de scripts/lib/git_op_targets.py. Se llama DESPUÉS del filtro
por líneas del hook y solo puede añadir bloqueos.

Uso:    readonly_command_judge.py   (la orden llega por stdin)
Salida: 0 = nada que bloquear; 3 = orden que modifica; 4 = no se puede analizar
        (detalle en stdout). Cualquier otro código también bloquea en el hook.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from git_op_targets import ASSIGN_RE, ParseError, lex  # noqa: E402

MAX_DEPTH = 6
DYN = "\x00"  # parte de una palabra cuyo valor no se ve
# Mismas listas que el hook, ancladas al principio de UNA orden.
CONSULTA = re.compile(r"git (status|log|diff|show|fetch|rev-parse|branch|remote|ls-files|check-ignore) "
                      r"|(ls|cat|grep|rg|find|wc|head|tail|awk|jq) |sed -n |python3? -c |bash -n ")
MUTACION = re.compile(r"^git (push|commit|merge|rebase|reset --hard|checkout \.|clean|stash)"
                      r"|^(rm|mv|cp) |install|^npm +i|apply_patch")
SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
# Opciones reconocidas. En un shell o envoltorio, cualquier otra bloquea.
SHELL_FLAGS = set("abcefhiklmnprstuvxBCDEHPT")
SHELL_LONG = {"--posix", "--norc", "--noprofile", "--restricted", "--login", "--noediting",
              "--verbose", "--debugger", "--version", "--help"}
SHELL_LONG_VALUE = {"--rcfile", "--init-file"}
# nombre: (letras sin valor, letras con valor, largas sin valor, largas con valor)
WRAPPERS = {
    "sudo": ("AbBEHiKknNPSsVvl", "CDghpRrTtUu",
             "askpass background bell preserve-env set-home login reset-timestamp remove-timestamp "
             "non-interactive no-update preserve-groups stdin shell version validate list help",
             "close-from chdir group host prompt chroot role type command-timeout other-user user"),
    "doas": ("Lns", "aCu", "", ""),
    "env": ("i0v", "uCSa",
            "ignore-environment null debug help version list-signal-handling default-signal "
            "ignore-signal block-signal", "unset chdir split-string argv0"),
    "command": ("pvV", "", "", ""),
    "builtin": ("", "", "", ""),
    "exec": ("cl", "a", "", ""),
    "nohup": ("", "", "help version", ""),
    "setsid": ("cfwhV", "", "ctty fork wait help version", ""),
    # sin -o/--output: escribe un fichero
    "time": ("apvqV", "f", "append portability verbose quiet help version", "format"),
    "timeout": ("vfp", "sk", "foreground preserve-status verbose help version", "signal kill-after"),
    "nice": ("", "n", "help version", "adjustment"),
    "ionice": ("thV", "cnpPu", "ignore help version", "class classdata pid pgid uid"),
    "stdbuf": ("", "ioe", "help version", "input output error"),
    "xargs": ("0rtpxo", "InLPsdEa",
              "null no-run-if-empty verbose interactive exit open-tty show-limits help version "
              "replace eof max-lines",
              "arg-file delimiter max-args max-procs max-chars process-slot-var"),
    "flock": ("sxeunoFhV", "wEc",
              "shared exclusive unlock nonblock nb no-fork close verbose help version",
              "timeout wait conflict-exit-code command"),
}
OPTIONAL_GLUED = {"xargs": "iel"}  # el valor, si lo hay, va pegado
RUNS_TEXT = {"env": ("S", "split-string"), "flock": ("c", "command")}  # el valor es una orden
# Descriptor o entrada estándar como guion: la orden no está en un fichero que exista.
STREAM = re.compile(r"/(dev/(stdin|fd/.*)|proc/.*/fd/.*)")
STDIN = re.compile(r"/(dev/(stdin|fd/0)|proc/(self|thread-self)/fd/0)")
LEADING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "}",
           "fi", "done", "esac"}
COMPOUND = {"{", "if", "while", "until", "for", "case", "select", "[["}
DATA = {"for", "case", "select"}  # lo que sigue son datos; sus sustituciones ya se juzgan
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"}
SINKS = {"/dev/null", "/dev/stdout", "/dev/stderr", "/dev/tty"}


class Mutates(Exception):
    pass


class Unreadable(Exception):
    pass


def word_text(segs):
    return "".join(v if k == "lit" else "~" + v if k == "tilde" else DYN for k, v in segs)


def judge(command, depth=0):
    if depth > MAX_DEPTH:
        raise Unreadable("demasiados niveles de subórdenes")
    if re.search(r"\$'[^'\n]*\\'", command):
        raise Unreadable("comillas $'…' con una comilla escapada")
    try:
        tokens = lex(command)
    except (ParseError, RecursionError) as e:
        raise Unreadable(str(e)) from None
    current, piped = [], False
    for tok in tokens + [("op", ";")]:
        if tok[0] != "op":
            current.append(tok)
            continue
        if current:
            simple(current, depth, piped)
        current, piped = [], tok[1] in ("|", "|&") or (piped and tok[1] == "(")


def inspect(segs, depth):
    """Sustituciones escondidas dentro de una palabra."""
    for kind, val in segs:
        if kind == "sub":
            judge(val, depth + 1)
        elif kind == "var" and val.startswith(("?arith:", "?complex:")):
            inner = val.split(":", 1)[1]
            if "`" in inner or re.search(r"\$\((?!\()|[<>]\(", inner) \
                    or (val.startswith("?complex:") and (inner.count("'") % 2 or inner.count('"') % 2)):
                raise Unreadable("sustitución dentro de ${…} o $((…))")


def simple(tokens, depth, piped):
    words, redir, stdin = [], None, None
    for tok in tokens:
        kind = tok[0]
        if kind == "redir":
            redir = tok[1]
        elif kind == "procsub":
            judge(tok[1], depth + 1)
            words.append(DYN)
            redir = None
        elif kind == "heredoc":
            body = tok[1]["body"]
            if not tok[1]["quoted"] and ("$(" in body or "`" in body):
                raise Unreadable("heredoc sin comillas con sustituciones")
            stdin = body
        else:
            inspect(tok[1], depth)
            text = word_text(tok[1])
            if redir is None:
                words.append(text)
                continue
            if redir == "<<<":
                stdin = text
            elif ">" in redir:  # también dentro de [[ … ]]: no se distingue con certeza
                if not (text in SINKS or (redir == ">&" and re.fullmatch(r"\d+-?|-", text))):
                    raise Mutates("redirección a fichero: %s %s" % (redir, text.replace(DYN, "$…")))
            redir = None
    words = command_words(words)
    if words and words[0] not in DATA:
        argv(words, depth, piped, stdin)


def command_words(words):
    """Quita palabras clave y asignaciones hasta el nombre de la orden."""
    k = 0
    while k < len(words):
        word = words[k]
        if word in LEADING or ASSIGN_RE.match(word):
            k += 1
        elif word == "function":  # el nombre no es una orden; el cuerpo sí se juzga
            k += 2
        elif word == "coproc":  # solo hay nombre si sigue una orden compuesta
            k += 2 if words[k + 2:k + 3] and words[k + 2] in COMPOUND else 1
        elif word == "time":
            k += 1
            while words[k:k + 1] in (["-p"], ["--"]):
                k += 1
        else:
            break
    return words[k:]


def program(word):
    """Nombre de la orden; lo que no se ve con certeza no se juzga: se bloquea."""
    if word in ("[", "[["):
        return word
    name = os.path.basename(word)
    if name.startswith("-"):
        raise Unreadable("el nombre de la orden empieza por «-»")
    if not name or DYN in name or re.search(r"[*?{\\]", name) or name.startswith("$"):
        raise Unreadable("el nombre de la orden no es literal")
    return name


def literal(text):
    if DYN in text:
        raise Unreadable("texto que se ejecuta y no es literal")
    return text


def argv(words, depth, piped, stdin):
    """Juzga una orden ya troceada."""
    if depth > MAX_DEPTH:
        raise Unreadable("demasiados niveles de subórdenes")
    name, args = program(words[0]), words[1:]
    if name == "eval":
        judge(literal(" ".join(args)), depth + 1)
        return
    if name in SHELLS:
        shell(name, args, depth, piped, stdin)
    elif name in (".", "source"):
        source(args, depth, piped, stdin)
    elif name in WRAPPERS:
        wrapper(name, args, depth, piped, stdin)
    elif name == "find":
        for k, a in enumerate(args):
            if a in ("-exec", "-execdir", "-ok", "-okdir"):
                inner = []
                for b in args[k + 1:]:
                    if b in (";", "+"):
                        break
                    inner.append(b)
                if inner:
                    argv(inner, depth + 1, False, None)
    elif name == "git":
        k = 0
        while k < len(args) and args[k].startswith("-"):
            k += 2 if args[k] in GIT_VALUE_OPTS else 1
        args = args[k:]
        if args and DYN in args[0]:
            raise Unreadable("subcomando de git no literal")
    line = " ".join([name] + args).replace(DYN, "$…") + " "
    if not CONSULTA.match(line) and MUTACION.search(line):
        raise Mutates(line.strip())


def stream_script(path, depth, piped, stdin):
    """Guion que llega por un descriptor: se juzga lo que se ve o se bloquea."""
    if STDIN.fullmatch(path) and stdin is not None:
        judge(literal(stdin), depth + 1)
    else:
        raise Unreadable("guion que llega por un descriptor y no se ve")


def script(path, depth, piped, stdin):
    norm = os.path.normpath(path)
    if STREAM.fullmatch(norm):
        stream_script(norm, depth, piped, stdin)
    elif not os.path.basename(path).strip(DYN):
        raise Unreadable("guion que no se ve")


def source(args, depth, piped, stdin):
    if args[:1] == ["--"]:
        args = args[1:]
    if not args:
        return
    if args[0].startswith("-"):
        raise Unreadable("opción no reconocida al cargar un guion")
    script(args[0], depth, piped, stdin)


def shell(name, args, depth, piped, stdin):
    flags, noexec, rcfile, k = set(), False, None, 0
    while k < len(args) and args[k].startswith(("-", "+")) and args[k] not in ("-", "--"):
        a = args[k]
        k += 1
        if a.startswith("--"):
            if a in SHELL_LONG_VALUE:
                rcfile = args[k] if k < len(args) else None
                k += 1
            elif a not in SHELL_LONG:
                raise Unreadable("opción de %s no reconocida: %s" % (name, a.replace(DYN, "$…")))
            continue
        on = a[0] == "-"
        for c in a[1:]:
            if c in "oO":  # cada una consume el argumento siguiente
                if c == "o" and k < len(args) and args[k] == "noexec":
                    noexec = on
                k += 1
                continue
            if c not in SHELL_FLAGS:
                raise Unreadable("opción de %s no reconocida: %s" % (name, a.replace(DYN, "$…")))
            if c == "n":
                noexec = on
            elif on or c in "cs":
                flags.add(c)
    if args[k:k + 1] in (["--"], ["-"]):
        k += 1
    rest = args[k:]
    if "i" in flags and rcfile is not None and (DYN in rcfile or STREAM.fullmatch(rcfile)):
        stream_script(rcfile, depth, piped, stdin)
    if noexec and "i" not in flags:  # un shell interactivo ignora -n
        return
    if "c" in flags:
        if not rest:
            raise Unreadable("%s -c sin orden visible" % name)
        judge(literal(rest[0]), depth + 1)
    elif rest and "s" not in flags:
        script(rest[0], depth, piped, stdin)
    elif stdin is not None:
        judge(literal(stdin), depth + 1)
    elif piped:
        raise Unreadable("%s lee la orden de una tubería" % name)


def option(name, args, k):
    """Lee la opción args[k]: (opción, valor o None, índice siguiente). Si no la
    reconoce, bloquea."""
    short, short_value, long_flags, long_value = WRAPPERS[name]
    a = args[k]
    unknown = Unreadable("opción de %s no reconocida: %s" % (name, a.replace(DYN, "$…")))
    if a.startswith("--"):
        key, eq, value = a[2:].partition("=")
        if key in long_value.split():
            if eq:
                return key, value, k + 1
            return key, args[k + 1] if k + 1 < len(args) else None, k + 2
        if key in long_flags.split():
            return key, None, k + 1
        raise unknown
    if name == "nice" and re.fullmatch(r"-\d+", a):
        return a, None, k + 1
    for j, c in enumerate(a[1:], 1):
        if c in short_value:
            if a[j + 1:]:
                return c, a[j + 1:], k + 1
            return c, args[k + 1] if k + 1 < len(args) else None, k + 2
        if c in OPTIONAL_GLUED.get(name, ""):
            break
        if c not in short:
            raise unknown
    return a, None, k + 1


def wrapper(name, args, depth, piped, stdin):
    k, positionals, options = 0, int(name in ("timeout", "flock")), True
    while k < len(args):
        a = args[k]
        if options and a == "--":
            options, k = False, k + 1
        elif options and a.startswith("-") and a != "-":
            key, value, k = option(name, args, k)
            if value is not None and key in RUNS_TEXT.get(name, ()):
                judge(literal(" ".join([value] + args[k:])), depth + 1)
                return
            if name == "command" and set(a[1:]) & set("vV"):
                return
        elif a == "-" or ASSIGN_RE.match(a):
            k += 1
        elif positionals:  # duración de timeout, fichero de flock
            positionals -= 1
            k += 1
        else:  # la orden envuelta; lo que la sigue son sus argumentos
            argv(args[k:], depth + 1, piped, stdin)
            return


def main():
    try:
        judge(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except Mutates as e:
        print(str(e)[:200])
        return 3
    except Unreadable as e:
        print(str(e)[:200])
        return 4
    return 0


if __name__ == "__main__":
    sys.exit(main())
