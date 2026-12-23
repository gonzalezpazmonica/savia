#!/usr/bin/env python3
# tren-final: de main (tren A) escapes, clases y rutas con espacio; de la PR 1837 (tren B) clases POSIX/negadas, salida -z y fallo cerrado si la candidata no casa (superconjunto).
"""Decide si una llamada Edit/MultiEdit/Write sobre .gitignore AÑADE alguna línea de whitelist de proyecto.

Lee el JSON del hook por stdin y evalúa el contenido RESULTANTE del fichero, no solo el texto nuevo:
editar únicamente el nombre dentro de una whitelist existente también publica otro proyecto.

Salida: 0 = no añade whitelist (o no es .gitignore) · 1 = añade whitelist · 2 = no se puede evaluar.
"""
import json
import os
import re
import sys

# GIT_* heredadas (plantilla, GIT_DIR...) cambian lo que el repo simulado considera ignorado.
for _k in [k for k in os.environ if k.startswith("GIT_")]:
    del os.environ[_k]

WL = re.compile(r"^\s*!\s*/?projects/")


def whitelist(text):
    return {line.strip() for line in text.splitlines() if WL.match(line)}


def main():
    try:
        data = json.loads(sys.stdin.read())
    except (ValueError, UnicodeDecodeError):
        return 2
    ti = data.get("tool_input") or {}
    path = ti.get("file_path") or ti.get("filePath") or ""
    if os.path.basename(path) != ".gitignore":
        return 0
    if not os.path.isabs(path):
        path = os.path.join(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd(), path)
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            current = fh.read()
    except FileNotFoundError:
        current = ""
    except OSError:
        return 2

    if "content" in ti:
        result = ti.get("content") or ""
    else:
        edits = ti.get("edits")
        if not isinstance(edits, list):
            edits = [ti]
        result = current
        for e in edits:
            old = e.get("old_string", e.get("oldString"))
            new = e.get("new_string", e.get("newString"))
            if not isinstance(old, str) or not isinstance(new, str):
                return 2
            if old not in result:
                # La edición fallará en la herramienta; por prudencia se evalúa el texto nuevo tal cual.
                result = result + "\n" + new
                continue
            result = result.replace(old, new) if e.get("replace_all") else result.replace(old, new, 1)
    if whitelist(result) - whitelist(current):
        return 1
    # Un .gitignore anidado (por ejemplo dentro de la carpeta de proyectos) se aplica sobre su propio
    # directorio y puede reincluir lo que la raíz excluye. La simulación aislada solo modela la raíz,
    # así que en uno anidado cualquier excepción (!) nueva bloquea.
    root = os.path.realpath(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
    if os.path.realpath(os.path.dirname(path)) != root:
        nuevas = {l.strip() for l in result.splitlines() if l.strip().startswith("!")} \
            - {l.strip() for l in current.splitlines() if l.strip().startswith("!")}
        return 1 if nuevas else 0
    # Lo que importa es qué rutas de proyecto dejan de estar ignoradas, no qué líneas cambian: borrar la
    # exclusión general o escribir la excepción con una clase de caracteres también publica.
    # Se pregunta al propio motor de git, con el .gitignore anterior y el resultante, en un repo aislado.
    return publicables_nuevas(current, result, os.path.dirname(path))


BASE = "pro" + "jects"

# Un carácter que pertenece a cada clase POSIX (git admite estas; el resto no casa con nada).
POSIX = {"alpha": "a", "alnum": "a", "lower": "a", "upper": "A", "digit": "1", "xdigit": "a",
         "graph": "a", "print": "a", "punct": ".", "space": " ", "blank": " "}


def _clase(pat, i):
    """Interpreta `[...]` desde pat[i] == '['. Devuelve (carácter_muestra, índice_siguiente) o None si no
    está cerrada (git la trata como literal). `\\X` y `[:nombre:]` se resuelven dentro de la clase."""
    n = len(pat)
    j = i + 1
    negada = j < n and pat[j] in "!^"
    if negada:
        j += 1
    miembros = []
    k = j
    primero = True
    while k < n:
        c = pat[k]
        if c == "]" and not primero:
            break
        primero = False
        if c == "[" and pat[k + 1:k + 2] == ":":
            fin = pat.find(":]", k + 2)
            if fin != -1:
                miembros.append(POSIX.get(pat[k + 2:fin], "x"))
                k = fin + 2
                continue
        if c == "\\" and k + 1 < n:
            miembros.append(pat[k + 1])
            k += 2
            continue
        miembros.append(c)
        k += 1
    if k >= n:
        return None
    if negada:
        muestra = next((m for m in "xyzqQ9_" if m not in miembros), "x")
    else:
        muestra = miembros[0] if miembros else "x"
    return muestra, k + 1


def literal(pat):
    """Ruta concreta que casa con un patrón de gitignore: `\\X` es el carácter X, `[...]` un carácter de la
    clase (con `[!a]`/`[^a]`, `[]a]`, `[[:alpha:]]` y `\\X` dentro de la clase), `*` y `?` una `x`. Un escape
    final sin carácter se descarta. Es una aproximación: `publicables_nuevas` comprueba con git que la
    candidata casa con su patrón y, si no, falla cerrado."""
    out, i, n = [], 0, len(pat)
    while i < n:
        c = pat[i]
        if c == "\\":
            if i + 1 < n:
                out.append(pat[i + 1])
            i += 2
        elif c == "[":
            r = _clase(pat, i)
            if r is None:  # clase sin cerrar: git la trata como literal
                out.append(c)
                i += 1
            else:
                out.append(r[0])
                i = r[1]
        elif c in "*?":
            out.append("x")
            i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def sin_blancos_finales(line):
    """Quita los espacios finales no escapados (como hace git; los tabuladores no se quitan) y los iniciales."""
    line = line.lstrip()
    while line.endswith(" ") and not _escapado(line, len(line) - 1):
        line = line[:-1]
    return line


def _escapado(line, idx):
    n = 0
    while idx - 1 - n >= 0 and line[idx - 1 - n] == "\\":
        n += 1
    return n % 2 == 1


def excepciones(*gitignores):
    """Patrones de excepción (!) de los .gitignore, sin el `!`."""
    out = []
    for text in gitignores:
        for line in text.splitlines():
            line = sin_blancos_finales(line)
            if line.startswith("!"):
                out.append(line[1:])
    return out


def candidatas(root, *gitignores):
    """Rutas de proyecto a comprobar: las existentes (dos niveles), las que nombran las excepciones
    (con las clases de caracteres resueltas a un carácter) y una sonda sintética."""
    out = {f"{BASE}/__sonda__/dato.txt"}
    for pat in excepciones(*gitignores):
        pat = literal(pat).strip("/")
        if pat:
            out.add(f"{pat}/dato.txt")
    base = os.path.join(root, BASE)
    try:
        for name in os.listdir(base)[:500]:
            out.add(f"{BASE}/{name}/dato.txt")
            sub = os.path.join(base, name)
            if os.path.isdir(sub):
                for inner in os.listdir(sub)[:50]:
                    out.add(f"{BASE}/{name}/{inner}")
    except OSError:
        pass
    return sorted(out)


def ignoradas(gitignore, paths, git):
    import subprocess
    import tempfile
    with tempfile.TemporaryDirectory() as d:
        if subprocess.run([git, "init", "-q", d], capture_output=True).returncode:
            raise OSError("git init")
        with open(os.path.join(d, ".gitignore"), "w") as fh:
            fh.write(gitignore)
        p = subprocess.run([git, "-C", d, "-c", "core.excludesFile=/dev/null", "check-ignore", "--no-index",
                            "-z", "--stdin"], input="\0".join(paths) + "\0", text=True, capture_output=True)
        if p.returncode not in (0, 1):
            raise OSError("git check-ignore")
        return {x for x in p.stdout.split("\0") if x}


def candidatas_validas(textos, git):
    """Cada excepción con clase o escape debe casar, según git, con la candidata que se generó para ella.
    Si no casa, el muestreo no representa al patrón y no se puede decidir: False (fallar cerrado)."""
    for pat in excepciones(*textos):
        if "[" not in pat and "\\" not in pat:
            continue
        cand = literal(pat).strip("/")
        if not cand:
            continue
        if f"{cand}/dato.txt" not in ignoradas(pat + "\n", [f"{cand}/dato.txt"], git):
            return False
    return True


def publicables_nuevas(current, result, root):
    import shutil
    git = shutil.which("git")
    if not git:
        return 2
    paths = candidatas(root, current, result)
    try:
        if not candidatas_validas((current, result), git):
            return 2
        antes = ignoradas(current, paths, git)
        despues = ignoradas(result, paths, git)
    except OSError:
        return 2
    return 1 if antes - despues else 0


if __name__ == "__main__":
    sys.exit(main())
