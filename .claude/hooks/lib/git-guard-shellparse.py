#!/usr/bin/env python3
"""git-guard-shellparse.py — analisis de la orden como shell para block-force-push.sh.

HOLD de Codex sobre la PR #1775, ronda 3, P1: las regex de GIT_AT no entienden argumentos compuestos del shell
(`git -c user.name='x y' push --force`). En vez de otra regex, la orden se separa en palabras como lo haria el
shell (comillas, barra invertida, separadores, redireccion, heredoc, comentario) y se analiza sobre esas palabras.
El texto que se pasa a sh/bash/zsh/eval/su/ssh/script (`-c "..."`) y el de echo/printf cuando la orden tiene una
via de ejecucion (tuberia, redireccion, sustitucion) se separa de nuevo, de forma recursiva (MAX_DEPTH).
Comillas sin cerrar o profundidad excedida: bloquea (fallo cerrado).

Ronda 4 (HOLD de Codex, P1): una orden como `cmd='<push forzado>'; eval "$cmd"` pasaba, porque un analisis estatico
nunca resuelve el valor de una expansion. Regla sintactica, como safe_rm_rf en #1795: si el texto que un shell va a
reinterpretar (eval, sh/bash/zsh -c, su -c, script -c, la orden remota de ssh, heredoc o here-string o `echo | sh`
hacia un shell) contiene una expansion que no se puede resolver de forma estatica ($VAR, ${..}, $(..), comillas
invertidas), BLOQUEA. Coste aceptado: `eval "$(ssh-agent)"` y parecidas quedan bloqueadas para los agentes, que
pueden hacer lo mismo sin eval. Tambien quedan bloqueadas `ssh host "cd $DIR && ls"` y `bash -c "echo $HOME"`: es la
forma mas comun en la practica y se acepta por la misma regla. Las formas literales se siguen analizando. Cuentan como
lector de la entrada estandar `sh -`, `bash /dev/stdin` y `source <(..)`; un here-string o heredoc de `cat`/`tee`/`cut`
que llega a un shell por una tuberia se trata como el de echo, y el de `source /dev/stdin <<< ..` se analiza como el de
un shell. El lector se calcula por tuberia, no por linea. Limite: un productor sin here-string ni heredoc
(`yes "$c" | head -1 | sh`) no se ve. Fuera de alcance (no es texto que un shell
reinterprete): `$cmd` como palabra de orden sin eval ni `echo | sh`, escribir a un fichero y ejecutarlo, y la
separacion en palabras de una variable en los argumentos de git (`git push $FLAGS origin x`, `git push "$@"`,
`"$S" -c '...'`): no se bloquea para que `git push origin "$BRANCH"` siga pasando.
Defensa de fondo: la proteccion de main en GitHub ya prohibe el force push y el borrado, tambien a los
administradores; este hook protege el resto de ramas y adelanta el error.

Misma gramatica y mismos casos que .opencode/plugins/guards/block-force-push.ts (shellWords + analyze); los dos
se prueban con la misma tabla en tests/hooks/test-block-force-push-tokenizer.bats.

Entrada: la orden en stdin. Salida: exit 2 con el motivo en stderr si bloquea; exit 0 si no.
"""
import re
import sys

MAX_DEPTH = 5

SEP = ";&|()`\n"
INTERPRETERS = {
    "sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "ash", "rbash", "mksh", "yash", "eval", "su", "ssh", "script",
}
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


# Marcador de una expansion opaca (variable, sustitucion de orden, comilla invertida) dentro de una palabra: su valor
# no se puede resolver de forma estatica. Ronda 4 de Codex sobre la PR #1775: regla sintactica, fallo cerrado. Si el
# texto que un shell va a reinterpretar (eval, sh -c, tuberia o here-string a un shell) lleva un marcador, bloquea.
MARK = "\x00"
SHELLS = {"sh", "bash", "zsh", "dash", "ksh", "tcsh", "csh", "fish", "ash", "rbash", "mksh", "yash"}
# Argumentos que significan «lee el programa de la entrada estandar» (`sh -`, `bash /dev/stdin`).
STDIN_PATHS = {"-", "/dev/stdin", "/dev/fd/0", "/proc/self/fd/0"}
SOURCERS = {"source", "."}
# ssh: opciones que consumen el argumento siguiente (el primer no-opcion restante es el host; lo demas, la orden remota).
SSH_VALUE_OPTS = set("bcDEeFIiJLlmOopQRSWw")
OPAQUE_MSG = (
    "expansion opaca ($VAR, ${..}, $(..) o comillas invertidas) dentro de texto que un shell va a reinterpretar "
    "(eval, sh -c, bash -c, zsh -c, ssh, su -c, tuberia o here-string a un shell): su valor no se puede resolver de "
    "forma estatica, asi que se bloquea (fallo cerrado). Escribe la orden literal, sin eval ni sh -c sobre variables."
)


class Stdin(str):
    """Palabra que un shell leera por la entrada estandar (cuerpo de heredoc o here-string); .opaque si lleva expansion."""

    opaque = False


class Cmd(list):
    """Orden simple; .grp identifica la lista (tuberia) a la que pertenece: `;`, `&&`, `||`, `&` y salto de linea la cortan."""

    grp = 0


class Unterminated(Exception):
    pass


def var_end(s, j):
    """Si s[j] abre una expansion de parametro ($x, ${..}, $1, $@...), indice tras ella; si no, None."""
    nx = s[j + 1:j + 2]
    if nx.isalpha() and nx.isascii() or nx == "_":
        k = j + 2
        while k < len(s) and (s[k].isalnum() and s[k].isascii() or s[k] == "_"):
            k += 1
        return k
    if nx and nx in "0123456789@*#?!$-":
        return j + 2
    if nx == "{":
        depth, k = 0, j + 1
        while k < len(s):
            if s[k] == "{":
                depth += 1
            elif s[k] == "}":
                depth -= 1
                if depth == 0:
                    return k + 1
            k += 1
        return len(s)
    return None


def has_opaque(body):
    """True si el texto (cuerpo de un heredoc sin comillas) lleva una expansion real ($x, ${..}, $(..), comilla invertida)."""
    j, n = 0, len(body)
    while j < n:
        c = body[j]
        if c == "\\":
            j += 2
        elif c == "`" or (c == "$" and (body[j + 1:j + 2] == "(" or var_end(body, j))):
            return True
        else:
            j += 1
    return False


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
    cmds, cur = [], Cmd()
    i, n = 0, len(s)
    buf, has = [], False
    pending = []  # (delimitador, quitar tabuladores, delimitador entre comillas)
    info.setdefault("grp", 0)
    info["grp"] += 1
    grp = info["grp"]

    def new_group():
        nonlocal grp
        info["grp"] += 1
        grp = info["grp"]

    def flush():
        nonlocal buf, has
        if has:
            cur.append("".join(buf))
        buf, has = [], False

    def end_cmd():
        nonlocal cur
        flush()
        if cur:
            cur.grp = grp
            cmds.append(cur)
        cur = Cmd()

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
                    out.append(MARK)
                    j = e
                elif s[j] == "`":
                    e = skip_bt(s, j)
                    info["sub"] = True
                    cmds.extend(shell_words(s[j + 1:e - 1], info))
                    out.append(MARK)
                    j = e
                elif s[j] == "$" and var_end(s, j):
                    out.append(MARK)
                    j = var_end(s, j)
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
                    word = Stdin("\n".join(body))
                    word.opaque = not quoted and has_opaque(word)
                    cur.append(word)
                    if not quoted:
                        cmds.extend(body_subs("\n".join(body), info))
                pending = []
            end_cmd()
            new_group()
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
            buf.append(MARK)
            has = True
            i = e
            continue
        if c == "$" and i + 1 < n and s[i + 1] == "(":
            # como la comilla invertida: contenido aparte y marcador en la orden actual
            e = skip_sub(s, i)
            info["sub"] = True
            cmds.extend(shell_words(s[i + 2:e - 1], info))
            buf.append(MARK)
            has = True
            i = e
            continue
        if c == "$" and var_end(s, i):
            buf.append(MARK)
            has = True
            i = var_end(s, i)
            continue
        if c in SEP:
            end_cmd()
            pipe = c == "|" and s[i + 1:i + 2] != "|" and s[i - 1:i] != "|"
            if c in ";" or (c == "&" and s[i - 1:i] != "|") or (c == "|" and not pipe):
                new_group()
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
                    word = Stdin(" ".join(ws))
                    word.opaque = MARK in word
                    cur.append(word)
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
    readers = {getattr(c, "grp", 0) for c in cmds if reads_stdin_shell(c)}
    for cmd in cmds:
        r = analyze_cmd(cmd, depth, exec_path, getattr(cmd, "grp", 0) in readers)
        if r:
            return r
    return None


def is_opt(w):
    return w.startswith("-") and len(w) > 1


def c_flag(w):
    """`-c`, `-lc`, `-ec`... de un shell (no `--opcion`)."""
    return w.startswith("-") and not w.startswith("--") and "c" in w[1:]


def shell_script_word(args):
    """Texto que un shell ejecuta por `-c`: la primera palabra que no es opcion tras la bandera con c."""
    for j, a in enumerate(args):
        if isinstance(a, Stdin):
            continue
        if c_flag(a):
            for x in args[j + 1:]:
                if not is_opt(x):
                    return x
            return None
    return None


def ssh_remote_words(args):
    """Palabras de la orden remota de ssh: lo que sigue al host (primer no-opcion que no es valor de una opcion)."""
    j, n = 0, len(args)
    while j < n:
        a = args[j]
        if is_opt(a):
            j += 2 if (len(a) == 2 and a[1] in SSH_VALUE_OPTS) else 1
        else:
            return args[j + 1:]
    return []


def reads_stdin_shell(cmd):
    """Un shell que leera la entrada estandar como programa (`| sh`, `| sh -`, `| bash /dev/stdin`, `| bash -s`,
    `| xargs sh`, `source <(..)`, sin -c ni script)."""
    for i, w in enumerate(cmd):
        if isinstance(w, Stdin):
            continue
        if base(w) in SOURCERS and all(ASSIGN.match(x) or base(x) in WRAPPERS for x in cmd[:i] if not isinstance(x, Stdin)):
            return not [a for a in cmd[i + 1:] if not isinstance(a, Stdin) and a not in STDIN_PATHS]
        if base(w) in SHELLS:
            args = cmd[i + 1:]
            if "xargs" in [base(x) for x in cmd[:i]]:
                return True
            if any(c_flag(a) for a in args if not isinstance(a, Stdin)):
                return False
            if "-s" in args:
                return True
            # el programa es el primer posicional: lector si es la entrada estandar o no hay ninguno. `-` y `--`
            # cierran las opciones; el valor de -o/-O/+o/--rcfile/--init-file no es un posicional.
            end, skip = False, False
            for a in args:
                if isinstance(a, Stdin):
                    continue
                if skip:
                    skip = False
                elif end:
                    return a in STDIN_PATHS
                elif a in ("-", "--"):
                    end = True
                elif a in ("--rcfile", "--init-file") or (a[:1] in "-+" and not a.startswith("--") and len(a) > 1 and a[-1] in "oO"):
                    skip = True
                elif is_opt(a) or a.startswith("+"):
                    continue
                else:
                    return a in STDIN_PATHS
            return True
    return False


def opaque_interp(b, args):
    """Expansion opaca en el texto que el interprete `b` reinterpreta (ronda 4): motivo de bloqueo o None."""
    if b == "eval":
        hit = any(MARK in a for a in args)
    elif b in SHELLS:
        txt = shell_script_word(args)
        hit = (txt is not None and MARK in txt) or any(isinstance(a, Stdin) and a.opaque for a in args)
    elif b == "ssh":
        hit = any(MARK in a for a in ssh_remote_words(args))
    elif b in ("su", "script"):
        hit = any(MARK in a for a in args)
    else:
        hit = False
    return OPAQUE_MSG if hit else None


def source_stdin(args, depth):
    """`source /dev/stdin <<< ..` / `. /dev/stdin <<EOF`: el here-string o heredoc propio es el programa que se ejecuta."""
    sw = [x for x in args if isinstance(x, Stdin)]
    rest = [x for x in args if not isinstance(x, Stdin)]
    if not sw or not rest or rest[0] not in STDIN_PATHS or rest[0] == "-":
        return None
    if any(x.opaque for x in sw):
        return OPAQUE_MSG
    return recurse([str(x) for x in sw], depth)


def recurse(words, depth):
    for w in words + [" ".join(words)]:
        if w and (re.search(r"\s", w) or MARK in w or base(w) == "git" or base(w) in INTERPRETERS):
            r = analyze(w, depth + 1, top=False)
            if r:
                return r
    return None


def env_split(words, depth):
    """`env -S 'git push -f'` / `--split-string=...` vuelve a trocear la cadena y la ejecuta."""
    for j, x in enumerate(words):
        rest = words[j + 1:]
        if (x in ("-S", "--split-string") or x.startswith("--split-string=") or re.match(r"^-[A-Za-z]*?S", x)) and any(
            MARK in y for y in words[j:]
        ):
            return OPAQUE_MSG
        if x in ("-S", "--split-string"):
            return recurse(rest, depth)
        if x.startswith("--split-string="):
            return recurse([x[len("--split-string="):]] + rest, depth)
        m = re.match(r"^-[A-Za-z]*?S(.*)$", x)
        if m and not x.startswith("--"):
            return recurse(([m.group(1)] if m.group(1) else []) + rest, depth)
    return None


def analyze_cmd(cmd, depth, exec_path, reader=False):
    if reader and exec_path:
        # productor de texto distinto de echo/printf (`cat <<< "$c" | sh`, `tee <<< ..`, `cut ..`): su here-string o
        # heredoc llega a un shell por la tuberia
        sw = [x for x in cmd if isinstance(x, Stdin)]
        if sw and not any(base(x) in INTERPRETERS for x in cmd if not isinstance(x, Stdin)):
            if any(x.opaque for x in sw):
                return OPAQUE_MSG
            r = recurse([str(x) for x in sw], depth)
            if r:
                return r
    wrapped = False
    for i, w in enumerate(cmd):
        b = base(w)
        if ASSIGN.match(w):
            continue
        if MARK in w:
            return analyze_git(cmd[i + 1:])  # la expansion puede ser git (`"$(which git)" push -f`, `$G push -f`)
        if b == "git":
            return analyze_git(cmd[i + 1:])
        if b in INTERPRETERS:
            return opaque_interp(b, cmd[i + 1:]) or recurse(cmd[i + 1:], depth)
        if b == "env":
            r = env_split(cmd[i + 1:], depth)
            if r:
                return r
        if b in ("echo", "printf"):
            # el marcador de una sustitucion ya analizada aparte no es texto de orden
            if not exec_path:
                return None
            if reader and any(MARK in x for x in cmd[i + 1:]):
                return OPAQUE_MSG  # `echo "$c" | sh`: el texto con expansion opaca llega a un shell
            return recurse([x.replace(MARK, "x") for x in cmd[i + 1:]], depth)
        if b in SOURCERS:
            return source_stdin(cmd[i + 1:], depth)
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
