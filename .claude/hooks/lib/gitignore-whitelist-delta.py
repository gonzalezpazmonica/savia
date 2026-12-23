#!/usr/bin/env python3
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
# Clase de caracteres: el primer elemento puede ser un escape (\]) o un ] literal ([]x]); el resto, escapes
# o cualquier carácter que no cierre la clase.
CLASE = re.compile(r"\[(\\.|\]|[^\]\\])(?:\\.|[^\]\\])*\]")


def limpiar(line):
    """Quita el salto de línea y los espacios finales NO escapados, como hace git (\\ + espacio al final
    es un espacio literal del nombre y se conserva)."""
    line = line.rstrip("\r\n")
    while line.endswith(" ") or line.endswith("\t"):
        barras = len(line[:-1]) - len(line[:-1].rstrip("\\"))
        if line.endswith(" ") and barras % 2 == 1:
            break
        line = line[:-1]
    return line.lstrip()


def resolver(pat):
    """Patrón de excepción -> ruta concreta que git casaría. Un carácter escapado (\\ espacio, \\#, \\!,
    \\*...) es literal y pierde la barra; un * o ? sin escapar pasa a 'x'; la clase [abc] pasa a 'a'."""
    out = []
    i = 0
    while i < len(pat):
        c = pat[i]
        if c == "\\" and i + 1 < len(pat):
            out.append(pat[i + 1])
            i += 2
            continue
        if c == "[":
            m = CLASE.match(pat, i)
            if m:
                g = m.group(1)
                out.append(g[1] if g.startswith("\\") else g)
                i = m.end()
                continue
        out.append("x" if c in "*?" else c)
        i += 1
    return "".join(out)


def candidatas(root, *gitignores):
    """Rutas de proyecto a comprobar: las existentes (dos niveles), las que nombran las excepciones
    (con escapes y clases de caracteres resueltos) y una sonda sintética."""
    out = {f"{BASE}/__sonda__/dato.txt"}
    for text in gitignores:
        for line in text.splitlines():
            line = limpiar(line)
            if line.startswith("!"):
                pat = resolver(line[1:]).strip("/")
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
                            "--stdin"], input="\n".join(paths) + "\n", text=True, capture_output=True)
        if p.returncode not in (0, 1):
            raise OSError("git check-ignore")
        # Una ruta por línea: las rutas con espacio no se parten.
        return set(p.stdout.splitlines())


def publicables_nuevas(current, result, root):
    import shutil
    git = shutil.which("git")
    if not git:
        return 2
    paths = candidatas(root, current, result)
    try:
        antes = ignoradas(current, paths, git)
        despues = ignoradas(result, paths, git)
    except OSError:
        return 2
    return 1 if antes - despues else 0


if __name__ == "__main__":
    sys.exit(main())
