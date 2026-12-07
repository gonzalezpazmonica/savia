#!/usr/bin/env python3
"""prefs_write_guard.py — vías de un agente para escribir ~/.savia/preferences.yaml.

G2 de pre-tribunal-gates.sh acepta como revisora lo que diga ese fichero, y un agente
con el mismo UID puede escribirlo. Lee una orden de shell por stdin; sale 3 con el
motivo en stdout si la orden puede escribir (crear, sobrescribir, mover, borrar,
enlazar, cambiar permisos) el fichero, o ejecutar savia-setup.sh autonomy /
savia-preferences.sh set|init|reset (que lo escriben por dentro). Sale 0 en otro caso.
Leer el fichero sigue permitido.

Es defensa en profundidad dentro de Claude Code/OpenCode, no contención: un guion
escrito antes y ejecutado después, o un proceso con el mismo UID fuera del frontend,
no se ven. La autenticidad fuerte llega con la credencial separada de SE-488.

Juzga el texto sin comillas ni barras (`pre'fer'ences`, `pre\\ferences`). Es
fail-closed: una redirección cuyo destino tiene una variable en el nombre del
fichero y la orden toca ~/.savia, o un intérprete con marcas de escritura que
nombra el fichero, se bloquean.
"""
import fnmatch
import os
import re
import sys

TARGET = "preferences.yaml"

# Siempre escriben o alteran el fichero si lo nombran.
ALWAYS = {"tee", "truncate", "sponge", "shred", "touch", "rm", "unlink", "patch", "ed", "ex", "vi", "vim",
          "nvim", "nano", "pico", "emacs", "mv", "chmod", "chown", "chattr", "setfacl", "mkfifo", "rename"}
# Escriben solo en su destino (último argumento); como origen son lectura.
DEST_LAST = {"cp", "install", "ln", "rsync", "scp"}
INPLACE = {"sed", "perl", "ruby", "yq", "awk", "gawk", "jq", "sd", "ed"}
INTERP = re.compile(r"^(python[0-9.]*|perl|ruby|node|nodejs|bun|deno|php|lua|tclsh|osascript|pwsh)$")
WRITE_MARKS = re.compile(
    r"(open\([^)]*,\s*[rb]*[wax+]|[\"'\s,(][wax]\+?b?[\"')]|write|dump|rename|replace|unlink|remove|copy|move|"
    r"chmod|chown|system|subprocess|popen|exec|truncate|symlink|link\(|sed|>|-i\b|\bsponge\b|\btee\b)", re.I)
INPLACE_FLAG = re.compile(r"(^|\s)(-[A-Za-z]*i[A-Za-z0-9.]*|--in-?place\S*|-i\S*)(\s|$)|inplace")
SEP = re.compile(r"\|\||&&|[;|&\n(){}`]|\$\(")
REDIR = re.compile(r"(?:\d*|&)>>?\|?\s*([^\s;|&()]+)")


def strip(cmd: str) -> str:
    cmd = cmd.replace("\\\r\n", "").replace("\\\n", "")
    return re.sub(r"[\"'\\]", "", cmd)


def mentions(tok: str) -> bool:
    low = tok.lower()
    if TARGET in low:
        return True
    base = os.path.basename(low.rstrip("/"))
    return any(c in base for c in "*?[") and fnmatch.fnmatch(TARGET, base)


def block(msg: str) -> None:
    print(f"escritura de ~/.savia/preferences.yaml por un agente: {msg}. "
          "Lo ejecuta la persona con ! o fuera de Claude Code.")
    sys.exit(3)


def judge(cmd: str) -> None:
    plain = strip(cmd)
    low = plain.lower()
    touches_savia = ".savia" in low or "~" in low or "$home" in low or "${home}" in low
    # 1. Redirecciones.
    for m in REDIR.finditer(plain):
        t = m.group(1)
        if mentions(t):
            block(f"redirección a {t}")
        if "$" in os.path.basename(t) and (".savia" in low or "preferences" in low):
            block(f"redirección con variable en el nombre ({t})")
    # 1b. Intérpretes: el código embebido lleva paréntesis y `;`, que parten el segmento; se juzga la orden entera.
    ftoks = plain.split()
    if mentions(low):
        for i, tk in enumerate(ftoks):
            if INTERP.match(os.path.basename(tk)) and WRITE_MARKS.search(" ".join(ftoks[i + 1:])):
                block(f"{os.path.basename(tk)} con marcas de escritura")
    # 2. Por segmento.
    for seg in SEP.split(plain):
        toks = seg.split()
        if not toks:
            continue
        sl = seg.lower()
        names = [os.path.basename(t) for t in toks]
        # Guiones de savia que lo escriben por dentro.
        if any(n == "savia-setup.sh" for n in names) and "autonomy" in toks:
            block("savia-setup.sh autonomy")
        if any(n == "savia-preferences.sh" for n in names):
            idx = names.index("savia-preferences.sh")
            sub = next((t for t in toks[idx + 1:] if not t.startswith("-")), "")
            if sub in ("set", "init", "reset"):
                block(f"savia-preferences.sh {sub}")
        if not mentions(sl) and not any(mentions(t) for t in toks):
            continue
        for i, n in enumerate(names):
            if n in ALWAYS:
                block(f"{n}")
            if n in DEST_LAST:
                args = [t for t in toks[i + 1:] if not t.startswith("-")]
                if args:
                    last = args[-1]
                    dirdest = last.endswith("/") or os.path.basename(last) in (".savia", ".", "~")
                    if mentions(last) or (dirdest and any(mentions(a) for a in args[:-1])):
                        block(f"{n} hacia el fichero")
            if n == "dd" and any(t.startswith("of=") and mentions(t) for t in toks):
                block("dd of=")
            if n in INPLACE and INPLACE_FLAG.search(" ".join(toks[i + 1:])):
                block(f"{n} en el sitio")
            if INTERP.match(n) and WRITE_MARKS.search(" ".join(toks[i + 1:])):
                block(f"{n} con marcas de escritura")
            if n in ("awk", "gawk") and "inplace" in sl:
                block("awk inplace")


def main() -> None:
    judge(sys.stdin.read())
    sys.exit(0)


if __name__ == "__main__":
    main()
