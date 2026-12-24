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
from merge_path_guard import VALUE_OPTS  # noqa: E402

MAX_DEPTH = 6
DYN = "\x00"  # parte de una palabra cuyo valor no se ve
# Mismas listas que el hook, ancladas al principio de UNA orden.
CONSULTA = re.compile(r"git (status|log|diff|show|fetch|rev-parse|branch|remote|ls-files|check-ignore) "
                      r"|(ls|cat|grep|rg|find|wc|head|tail|awk|jq) |sed -n |python3? -c |bash -n ")
MUTACION = re.compile(r"^git (push|commit|merge|rebase|reset --hard|checkout \.|clean|stash)"
                      r"|^(rm|mv|cp) |install|^npm +i|apply_patch")
SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}
WRAPPERS = {"sudo", "doas", "env", "command", "builtin", "exec", "nohup", "setsid", "time",
            "timeout", "nice", "ionice", "stdbuf", "xargs", "flock"}
LEADING = {"if", "then", "elif", "else", "while", "until", "do", "!", "{", "}", "time",
           "fi", "done", "esac", "coproc", "function"}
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
    current, piped, in_test = [], False, False
    for tok in tokens + [("op", ";")]:
        if tok[0] != "op":
            current.append(tok)
            continue
        if current:
            in_test = simple(current, depth, piped, in_test)
        current, piped = [], tok[1] in ("|", "|&")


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


def simple(tokens, depth, piped, in_test):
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
                if text == "[[":
                    in_test = True
                elif text == "]]":
                    in_test = False
                continue
            if redir == "<<<":
                stdin = text
            elif ">" in redir and not in_test:
                if not (text in SINKS or (redir == ">&" and re.fullmatch(r"\d+-?|-", text))):
                    raise Mutates("redirección a fichero: %s %s" % (redir, text.replace(DYN, "$…")))
            redir = None
    while words and (words[0] in LEADING or ASSIGN_RE.match(words[0])):
        words = words[1:]
    if words and words[0] not in DATA:
        argv(words, depth, piped, stdin)
    return in_test


def program(word):
    """Nombre de la orden; lo que no se ve con certeza no se juzga: se bloquea."""
    if word in ("[", "[["):
        return word
    name = os.path.basename(word)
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
    elif name in (".", "source") and args and args[0] == DYN:
        raise Unreadable("carga de un guion que no se ve")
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


def shell(name, args, depth, piped, stdin):
    flags, k = "", 0
    while k < len(args) and args[k].startswith(("-", "+")) and args[k] != "-":
        if not args[k].startswith("--"):
            flags += args[k][1:]
        k += 2 if args[k] in ("-o", "+o", "-O", "+O") else 1
    rest = args[k:]
    if "n" in flags:
        return
    if "c" in flags:
        if rest:
            judge(literal(rest[0]), depth + 1)
    elif rest and "s" not in flags and rest[0] != "-":
        if not os.path.basename(rest[0]).strip(DYN):
            raise Unreadable("guion que no se ve")
    elif stdin is not None:
        judge(literal(stdin), depth + 1)
    elif piped:
        raise Unreadable("%s lee la orden de una tubería" % name)


def wrapper(name, args, depth, piped, stdin):
    if name == "command" and args and args[0] in ("-v", "-V"):
        return
    takes_value, k, positionals = VALUE_OPTS.get(name, set()), 0, int(name in ("timeout", "flock"))
    while k < len(args):
        a = args[k]
        if (name == "env" and (a == "-S" or a.startswith("--split-string"))) \
                or (name == "flock" and a in ("-c", "--command")):
            judge(literal(" ".join(args[k + 1:]) or a.partition("=")[2]), depth + 1)
            return
        if a.startswith("-"):
            k += 2 if a in takes_value else 1
        elif ASSIGN_RE.match(a):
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
