#!/usr/bin/env python3
"""agent-description-trigger-check.py — SE-145 (cierre, enmienda 2026-12-01).

Comprueba que la `description:` de cada agente dice CUÁNDO usarlo, con el
mismo criterio que SE-209 aplica a las skills: debe contener `when`,
`cuando`, `usar` o `use` como palabra completa (sin distinguir mayúsculas).

Uso:
  agent-description-trigger-check.py DIR [DIR ...]
  agent-description-trigger-check.py --parity DIR_A DIR_B

--parity: los agentes con el mismo fichero en ambos directorios deben tener
la misma description (los frontends Claude Code y OpenCode no divergen).

Salida: 0 ok | 1 incumplimientos | 2 uso o directorio inexistente.
Solo stdlib; lee los ficheros *.md de primer nivel de cada directorio.
"""
import os
import re
import sys

TRIGGER = re.compile(r"(?i)(^|[^\w])(when|cuando|usar|use)([^\w]|$)")


def description(path):
    """Devuelve la description del frontmatter (escalar, comillas o bloque > |), también de varias líneas."""
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().split("\n")
    if not lines or lines[0].strip() != "---":
        return None
    fm = []
    for line in lines[1:]:
        if line.strip() == "---":
            break
        fm.append(line)
    for i, line in enumerate(fm):
        m = re.match(r"^description:\s*(.*)$", line)
        if not m:
            continue
        value = m.group(1).strip()
        if value[:1] in (">", "|"):
            block = []
            for nxt in fm[i + 1:]:
                if nxt and not nxt[0].isspace():
                    break
                block.append(nxt.strip())
            return " ".join(b for b in block if b).strip()
        # Escalar plano o entre comillas que sigue en líneas sangradas (YAML
        # lo pliega con un espacio): se lee entero, no solo la primera línea.
        for nxt in fm[i + 1:]:
            if nxt and not nxt[0].isspace():
                break
            if nxt.strip():
                value = f"{value} {nxt.strip()}"
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
            value = value[1:-1]
        return value.strip()
    return None


def agents(directory):
    return sorted(
        f for f in os.listdir(directory)
        if f.endswith(".md") and os.path.isfile(os.path.join(directory, f))
    )


def check_dirs(dirs):
    bad = []
    for d in dirs:
        for f in agents(d):
            desc = description(os.path.join(d, f))
            if not desc:
                bad.append(f"{d}/{f}: sin description")
            elif not TRIGGER.search(desc):
                bad.append(f"{d}/{f}: description sin disparo (when/cuando/usar/use)")
    return bad


def check_parity(a, b):
    bad = []
    for f in sorted(set(agents(a)) & set(agents(b))):
        da = description(os.path.join(a, f))
        db = description(os.path.join(b, f))
        if da != db:
            bad.append(f"{f}: description distinta entre {a} y {b}")
    return bad


def main(argv):
    parity = argv[:1] == ["--parity"]
    dirs = argv[1:] if parity else argv
    if not dirs or (parity and len(dirs) != 2):
        print(__doc__.strip().split("\n\n")[1], file=sys.stderr)
        return 2
    for d in dirs:
        if not os.path.isdir(d):
            print(f"ERROR: no existe el directorio {d}", file=sys.stderr)
            return 2
    bad = check_parity(*dirs) if parity else check_dirs(dirs)
    for line in bad:
        print(line)
    if bad:
        print(f"FAIL: {len(bad)} agente(s) — SE-145", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
