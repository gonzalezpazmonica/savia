#!/usr/bin/env python3
"""git-guard-shellparse.py — analisis de la orden como shell para block-force-push.sh.

HOLD de Codex sobre la PR #1775, ronda 3, P1: las regex de GIT_AT no entienden argumentos compuestos del shell
(`git -c user.name='x y' push --force`). En vez de otra regex, la orden se separa en palabras como lo haria el
shell (comillas, barra invertida, separadores, redireccion, heredoc, comentario) y se analiza sobre esas palabras.
El texto que se pasa a sh/bash/zsh/eval/su/ssh/script (`-c "..."`) y el de echo/printf cuando la orden tiene una
via de ejecucion (tuberia, redireccion, sustitucion) se separa de nuevo, de forma recursiva (MAX_DEPTH).
Comillas sin cerrar o profundidad excedida: bloquea (fallo cerrado).

Misma gramatica y mismos casos que .opencode/plugins/guards/block-force-push.ts (shellWords + analyze); los dos
se prueban con la misma tabla en tests/hooks/test-block-force-push-tokenizer.bats.

Entrada: la orden en stdin. Salida: exit 2 con el motivo en stderr si bloquea; exit 0 si no.
"""
import re
import sys

MAX_DEPTH = 5

SEP = ";&|()`\n"
INTERPRETERS = {"sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "ash", "eval", "su", "ssh", "script"}
WRAPPERS = {
    "env", "command", "builtin", "sudo", "doas", "pkexec", "runuser", "nohup", "time", "exec", "xargs", "nice",
    "ionice", "stdbuf", "setsid", "timeout", "strace", "ltrace", "unbuffer", "watch", "flock", "chroot", "find",
    "parallel", "firejail", "proxychains", "then", "do", "else", "if", "elif", "while", "until", "!", "{",
}
VALUE_OPTS = {"-c", "-C", "--git-dir", "--work-tree", "--namespace", "--super-prefix", "--config-env", "--attr-source"}
ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
# La sustitucion (`$(`, comilla invertida) cuenta como via de ejecucion solo si shell_words la reconoce como real
# (info["sub"]); una comilla invertida literal (comillas simples, escapada, heredoc sin interpolar) no lo es.
EXEC_PATH = re.compile(r"""[>]|(^|[^|])\|([^|]|$)|<\(|\$\{(\s|\||$)|printf\s+["']?-v""")


class Unterminated(Exception):
    pass


def skip_bt(s, k):
    """Indice tras la comilla invertida que cierra la abierta en k (sin cerrar => Unterminated)."""
    n = len(s)
    j = k + 1
    while j < n and s[j] != "`":
        j += 2 if s[j] == "\\" else 1
    if j >= n:
        raise Unterminated()
    return j + 1


def skip_dq(s, k):
    """Indice tras las comillas dobles abiertas en k; anida `$(...)` y comillas invertidas como el shell."""
    n = len(s)
    j = k + 1
    while j < n and s[j] != '"':
        if s[j] == "\\":
            j += 2
        elif s[j] == "$" and s[j + 1:j + 2] == "(":
            j = skip_sub(s, j)
        elif s[j] == "`":
            j = skip_bt(s, j)
        else:
            j += 1
    if j >= n:
        raise Unterminated()
    return j + 1


def skip_sub(s, k):
    """Indice tras el `)` que cierra el `$(` de k. Comillas, anidamiento y heredocs (su cuerpo es literal)."""
    n = len(s)
    j = k + 2
    depth = 1
    pending = []
    while j < n:
        c = s[j]
        if c == "\\":
            j += 2
        elif c == "'":
            e = s.find("'", j + 1)
            if e < 0:
                raise Unterminated()
            j = e + 1
        elif c == '"':
            j = skip_dq(s, j)
        elif c == "`":
            j = skip_bt(s, j)
        elif c == "$" and s[j + 1:j + 2] == "(":
            j = skip_sub(s, j)
        elif c == "(":
            depth += 1
            j += 1
        elif c == ")":
            depth -= 1
            j += 1
            if depth == 0:
                return j
        elif s.startswith("<<", j) and not s.startswith("<<<", j):
            j += 2
            strip = s[j:j + 1] == "-"
            if strip:
                j += 1
            while j < n and s[j] in " \t":
                j += 1
            e = skip_word(s, j)
            pending.append((re.sub(r"""['"\\]""", "", s[j:e]), strip))
            j = e
        elif c == "\n" and pending:
            j += 1
            for delim, strip in pending:
                while j < n:
                    e = s.find("\n", j)
                    line = s[j:] if e < 0 else s[j:e]
                    j = n if e < 0 else e + 1
                    if (line.lstrip("\t") if strip else line) == delim:
                        break
            pending = []
        else:
            j += 1
    raise Unterminated()


def skip_word(s, k):
    """Indice tras la palabra que empieza en k (respeta comillas y barra invertida; sin cerrar => Unterminated)."""
    n = len(s)
    while k < n and s[k] not in " \t\r\n" and s[k] not in SEP and s[k] not in "<>":
        c = s[k]
        if c == "\\":
            k += 2
        elif c == "'":
            e = s.find("'", k + 1)
            if e < 0:
                raise Unterminated()
            k = e + 1
        elif c == '"':
            k = skip_dq(s, k)
        else:
            k += 1
    return k


def body_subs(body, info):
    """Ordenes de las sustituciones reales (`$(...)`, comilla invertida sin escapar) del cuerpo de un heredoc sin comillas."""
    cmds = []
    j, n = 0, len(body)
    while j < n:
        c = body[j]
        if c == "\\":
            j += 2
        elif c == "`":
            e = skip_bt(body, j)
            info["sub"] = True
            cmds.extend(shell_words(body[j + 1:e - 1], info))
            j = e
        elif c == "$" and body[j + 1:j + 2] == "(":
            e = skip_sub(body, j)
            info["sub"] = True
            cmds.extend(shell_words(body[j + 2:e - 1], info))
            j = e
        else:
            j += 1
    return cmds


def shell_words(s, info=None):
    """Lista de ordenes simples; cada una es una lista de palabras sin comillas. Un cuerpo de heredoc es una palabra."""
    info = {} if info is None else info
    cmds, cur = [], []
    i, n = 0, len(s)
    buf, has = [], False
    pending = []  # (delimitador, quitar tabuladores, delimitador entre comillas)

    def flush():
        nonlocal buf, has
        if has:
            cur.append("".join(buf))
        buf, has = [], False

    def end_cmd():
        nonlocal cur
        flush()
        if cur:
            cmds.append(cur)
        cur = []

    while i < n:
        c = s[i]
        if c == "\\":
            if i + 1 < n and s[i + 1] == "\n":
                i += 2
                continue
            if i + 1 < n:
                buf.append(s[i + 1])
                has = True
            i += 2
            continue
        if c == "'":
            e = s.find("'", i + 1)
            if e < 0:
                raise Unterminated()
            buf.append(s[i + 1:e])
            has = True
            i = e + 1
            continue
        if c == "$" and i + 1 < n and s[i + 1] == "'":
            j = i + 2
            while j < n and s[j] != "'":
                j += 2 if s[j] == "\\" else 1
            if j >= n:
                raise Unterminated()
            buf.append(s[i + 2:j])
            has = True
            i = j + 1
            continue
        if c == '"':
            j = i + 1
            out = []
            while j < n and s[j] != '"':
                if s[j] == "$" and s[j + 1:j + 2] == "(":
                    # sustitucion real: su contenido es otra orden; en la palabra queda un marcador
                    e = skip_sub(s, j)
                    info["sub"] = True
                    cmds.extend(shell_words(s[j + 2:e - 1], info))
                    out.append("$()")
                    j = e
                elif s[j] == "`":
                    e = skip_bt(s, j)
                    info["sub"] = True
                    cmds.extend(shell_words(s[j + 1:e - 1], info))
                    out.append("$()")
                    j = e
                elif s[j] == "\\" and j + 1 < n:
                    if s[j + 1] in '"\\$`':
                        out.append(s[j + 1])
                    elif s[j + 1] != "\n":
                        out.append(s[j:j + 2])
                    j += 2
                else:
                    out.append(s[j])
                    j += 1
            if j >= n:
                raise Unterminated()
            buf.append("".join(out))
            has = True
            i = j + 1
            continue
        if c == "#" and not has:
            while i < n and s[i] != "\n":
                i += 1
            continue
        if c == "\n":
            flush()
            i += 1
            if pending:
                # los cuerpos de heredoc se adjuntan a la orden que los abrio
                for delim, strip, quoted in pending:
                    body = []
                    while i < n:
                        e = s.find("\n", i)
                        line = s[i:] if e < 0 else s[i:e]
                        i = n if e < 0 else e + 1
                        if (line.lstrip("\t") if strip else line) == delim:
                            break
                        body.append(line)
                    cur.append("\n".join(body))
                    if not quoted:
                        cmds.extend(body_subs("\n".join(body), info))
                pending = []
            end_cmd()
            continue
        if c in " \t\r":
            flush()
            i += 1
            continue
        if c == "`":
            # sustitucion con comilla invertida: su contenido es otra orden; en la actual queda un marcador
            e = skip_bt(s, i)
            info["sub"] = True
            cmds.extend(shell_words(s[i + 1:e - 1], info))
            buf.append("$()")
            has = True
            i = e
            continue
        if c == "$" and i + 1 < n and s[i + 1] == "(":
            # como la comilla invertida: contenido aparte y marcador en la orden actual
            e = skip_sub(s, i)
            info["sub"] = True
            cmds.extend(shell_words(s[i + 2:e - 1], info))
            buf.append("$()")
            has = True
            i = e
            continue
        if c in SEP:
            end_cmd()
            i += 1
            continue
        if c in "<>":
            flush()
            j = i
            while j < n and s[j] in "<>":
                j += 1
            op = s[i:j]
            if j < n and s[j] == "&":
                j += 1
            if j < n and s[j] == "(":  # <( >( sustitucion de proceso
                end_cmd()
                i = j + 1
                continue
            k = j
            while k < n and s[k] in " \t":
                k += 1
            if op.startswith("<<") and not op.startswith("<<<"):
                e = skip_word(s, k)
                delim = re.sub(r"""['"\\]""", "", s[k:e])
                pending.append((delim, op == "<<-", delim != s[k:e]))
                i = e
                continue
            if op == "<<<" and k < n and s[k] not in SEP and s[k] not in "<>":
                # here-string: su palabra es texto que recibe la orden (un interprete lo ejecuta)
                e = skip_word(s, k)
                for ws in shell_words(s[k:e], info):
                    cur.append(" ".join(ws))
                i = e
                continue
            # el destino de la redireccion no es un argumento de la orden
            i = skip_word(s, k) if k < n and s[k] not in SEP and s[k] not in "<>" else k
            continue
        buf.append(c)
        has = True
        i += 1
    end_cmd()
    return cmds


def base(w):
    return w.rsplit("/", 1)[-1]


def dest_is_main(arg):
    d = arg.rsplit(":", 1)[-1] if ":" in arg else arg
    d = d.lstrip("+")
    if d.startswith("refs/heads/"):
        d = d[len("refs/heads/"):]
    elif d.startswith("heads/"):
        d = d[len("heads/"):]
    else:
        m = re.match(r"refs/remotes/[^/]+/(.*)$", d)
        if m:
            d = m.group(1)
    return d in ("main", "master")


def analyze_git(args):
    """args: palabras tras `git`. Devuelve el motivo del bloqueo o None."""
    i, n = 0, len(args)
    while i < n and args[i].startswith("-"):
        i += 2 if args[i] in VALUE_OPTS else 1
    if i >= n:
        return None
    sub, rest = args[i], args[i + 1:]
    if sub == "push":
        force = lease = alln = main = False
        for a in rest:
            if a.startswith("--force-with-lease"):
                lease = True
            elif a in ("--force", "--mirror") or re.match(r"^-[A-Za-z]*f[A-Za-z]*$", a):
                force = True
            elif a == "--all":
                alln = True
            elif not a.startswith("-"):
                if a.startswith("+") or ":+" in a:
                    force = True
                if dest_is_main(a):
                    main = True
        if force:
            return "git push --force no esta permitido. Usa --force-with-lease."
        if main:
            return "push directo a main/master no permitido. Usa rama + PR."
        if lease and alln:
            return "--force-with-lease a main/master no permitido."
    elif sub == "commit" and "--amend" in rest:
        return "git commit --amend puede destruir commits anteriores."
    elif sub == "reset" and "--hard" in rest:
        return "git reset --hard puede perder trabajo."
    return None


def analyze(s, depth=0, top=True):
    if depth > MAX_DEPTH:
        return "anidamiento de shell demasiado profundo (fallo cerrado)"
    info = {}
    try:
        cmds = shell_words(s, info)
    except Unterminated:
        if top or re.search("git", s, re.I):
            return "comillas sin cerrar: la orden no se puede analizar (fallo cerrado)"
        return None
    exec_path = bool(EXEC_PATH.search(s)) or info.get("sub", False)
    for cmd in cmds:
        r = analyze_cmd(cmd, depth, exec_path)
        if r:
            return r
    return None


def recurse(words, depth):
    for w in words + [" ".join(words)]:
        if w and (re.search(r"\s", w) or "$(" in w or "`" in w or base(w) == "git" or base(w) in INTERPRETERS):
            r = analyze(w, depth + 1, top=False)
            if r:
                return r
    return None


def env_split(words, depth):
    """`env -S 'git push -f'` / `--split-string=...` vuelve a trocear la cadena y la ejecuta."""
    for j, x in enumerate(words):
        rest = words[j + 1:]
        if x in ("-S", "--split-string"):
            return recurse(rest, depth)
        if x.startswith("--split-string="):
            return recurse([x[len("--split-string="):]] + rest, depth)
        m = re.match(r"^-[A-Za-z]*?S(.*)$", x)
        if m and not x.startswith("--"):
            return recurse(([m.group(1)] if m.group(1) else []) + rest, depth)
    return None


def analyze_cmd(cmd, depth, exec_path):
    wrapped = False
    for i, w in enumerate(cmd):
        b = base(w)
        if ASSIGN.match(w):
            continue
        if "$(" in w or "`" in w:
            return analyze_git(cmd[i + 1:])  # la sustitucion puede ser git (`"$(which git)" push -f`)
        if b == "git":
            return analyze_git(cmd[i + 1:])
        if b in INTERPRETERS:
            return recurse(cmd[i + 1:], depth)
        if b == "env":
            r = env_split(cmd[i + 1:], depth)
            if r:
                return r
        if b in ("echo", "printf"):
            # el marcador de una sustitucion ya analizada aparte no es texto de orden
            return recurse([x.replace("$()", "x") for x in cmd[i + 1:]], depth) if exec_path else None
        if b in WRAPPERS or w in ("-exec", "-execdir"):
            wrapped = True
            continue
        if wrapped:
            continue  # opcion o argumento de un envoltorio (`sudo -u x git`, `timeout 30 git`)
        return None
    return None


def main():
    r = analyze(sys.stdin.read())
    if r:
        sys.stderr.write("BLOQUEADO: " + r + "\n")
        sys.exit(2)
    sys.exit(0)


if __name__ == "__main__":
    main()
