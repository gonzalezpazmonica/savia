#!/usr/bin/env python3
"""mask_inert_args.py — sustituye por `_` los argumentos entre comillas de las búsquedas e impresiones
(`grep`, `rg`, `echo`, `printf`) cuyo texto ninguna parte de la orden puede ejecutar ni guardar, para que un
guard que mira la orden no tome por orden el texto que se busca.

Uso:    mask_inert_args.py   (orden por stdin, orden filtrada por stdout)

Ante cualquier duda la orden sale intacta, y el guard la juzga entera:
  - no se puede analizar (comillas sin cerrar, `$'…'`…), o lleva heredoc, sustitución de proceso, subshell
    o `case`;
  - cambia el estado del shell: asignaciones, o cualquier palabra reservada u orden interna fuera de
    SHELL_SAFE (`exec`, `hash`, `export`, `eval`, `{`, `if`, `function`…), o `printf -v`;
  - argv0 no literal.
Dentro de una orden así de simple, solo se enmascara una búsqueda cuando ella y todo lo que recibe su salida
(el resto de la tubería, hacia la derecha) es de DATA y no la redirige a un fichero. Lo que va antes en la
tubería no ve ese texto y se juzga como estaba, igual que el resto de la orden. Una palabra con expansiones
(`"$x"`, `"$(…)"`) no se enmascara.

Reutiliza el lexer de git_op_targets.py. Sin dependencias externas; sin red.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import git_op_targets as shell  # noqa: E402

# Solo leen ficheros o escriben en su salida: su texto no se ejecuta si la salida no va a otro sitio.
TEXT = {"grep", "egrep", "fgrep", "rg", "echo", "printf"}
DATA = TEXT | {"ls", "head", "tail", "wc", "cat", "cut", "tr", "cd", "pwd", "true", "false"}
# Palabras reservadas y órdenes internas de bash (`compgen -k`, `compgen -b`): solo estas no pueden cambiar
# qué programa responde a un nombre ni a dónde va la salida. Cualquier otra interna deja la orden intacta.
SHELL_WORDS = frozenset("""
if then else elif fi case esac for select while until do done in function time { } ! [[ ]] coproc
. : [ alias bg bind break builtin caller cd command compgen complete compopt continue declare dirs disown
echo enable eval exec exit export false fc fg getopts hash help history jobs kill let local logout mapfile
popd printf pushd pwd read readarray readonly return set shift shopt source suspend test times trap true
type typeset ulimit umask unalias unset wait
""".split())
SHELL_SAFE = {"cd", "echo", "printf", "true", "false", "pwd", "test", "[", ":", "wait", "exit"}
PLAIN_NAME = re.compile(r"[A-Za-z0-9_./+-]+")
# `rg` ejecuta el programa que le den estas opciones.
RG_RUNS = ("--pre", "--hostname-bin")


def _commands(command):
    """Tuberías de la orden: [[{words, spans, writes}]]; None si no se puede asegurar nada de ella."""
    spans = []
    try:
        tokens = shell.lex(command, spans)
    except shell.ParseError:
        return None
    pipes, pipe = [], []
    cur = {"words": [], "spans": [], "writes": False}
    index, redir, last = 0, None, None
    for token in tokens + [("op", ";")]:
        # `a |⏎ b` sigue siendo una tubería: el salto tras `|` no la corta.
        if token == ("op", "\n") and last in (("op", "|"), ("op", "|&")):
            continue
        last = token
        kind = token[0]
        if kind == "word":
            text = shell.expand(token[1], shell.Ctx(shell.UNKNOWN, shell.UNKNOWN))
            span = spans[index]
            index += 1
            if redir is None:
                cur["words"].append(text)
                cur["spans"].append(span)
                continue
            fd_dup = redir == ">&" and text is not None and text.isdigit()
            if ">" in redir and not fd_dup and text != "/dev/null":
                cur["writes"] = True
            redir = None
        elif kind == "redir":
            redir = token[1]
        elif kind == "op":
            if token[1] in ("(", ")", ";;"):
                return None
            if cur["words"] or cur["writes"]:
                pipe.append(cur)
            cur, redir = {"words": [], "spans": [], "writes": False}, None
            if token[1] not in ("|", "|&") and pipe:
                pipes.append(pipe)
                pipe = []
        else:  # heredoc, sustitución de proceso
            return None
    return pipes


def _keeps_shell(words):
    """La orden no cambia qué ejecutan las demás ni a dónde escriben."""
    if not words:
        return True
    head = words[0]
    # Un nombre con llaves, comodines o corchetes puede expandirse a otra cosa (`{exec,}`).
    if head is None or shell.ASSIGN_RE.match(head) or not (head in SHELL_WORDS or PLAIN_NAME.fullmatch(head)):
        return False
    if head == "printf" and any(w is None or w.startswith("-v") for w in words[1:]):
        return False
    return head not in SHELL_WORDS or head in SHELL_SAFE


def mask(command):
    pipes = _commands(command)
    if pipes is None or not all(_keeps_shell(c["words"]) for p in pipes for c in p):
        return command
    cut = []
    for pipe in pipes:
        # De derecha a izquierda: el texto de un miembro solo llega a él y a los que van detrás.
        for c in reversed(pipe):
            words = c["words"]
            if c["writes"] or not words or words[0] not in DATA:
                break
            if words[0] == "rg" and any(w is None or w.startswith(RG_RUNS) for w in words[1:]):
                break
            if words[0] not in TEXT:
                continue
            for word, (a, b) in zip(words[1:], c["spans"][1:]):
                if word is not None and any(q in command[a:b] for q in "'\"\\"):
                    cut.append((a, b))
    for a, b in sorted(cut, reverse=True):
        command = command[:a] + "_" + command[b:]
    return command


def main():
    command = sys.stdin.read()
    try:
        out = mask(command)
    except Exception:  # RecursionError incluido: el guard juzga la orden entera
        out = command
    sys.stdout.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
