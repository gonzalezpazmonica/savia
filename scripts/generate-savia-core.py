#!/usr/bin/env python3
"""generate-savia-core.py — SE-511 S2 (D1): bloque compacto de arranque.

Genera docs/rules/domain/savia-core.md extrayendo, literal y en orden fijo,
las regiones marcadas en las fuentes de verdad:

    <!-- savia-core:<id> -->
    ...texto...
    <!-- /savia-core:<id> -->

más la frase corta de identidad (<!-- identity:short -->, SE-483). El tier es
L1 si CLAUDE.md importa el bloque y L2 si no (se carga o no en cada turno). El bloque
no se redacta a mano: se edita la fuente y se regenera (AC-5).

Uso:
  python3 scripts/generate-savia-core.py            escribe el bloque
  python3 scripts/generate-savia-core.py --check    exit 1 si el bloque difiere
  python3 scripts/generate-savia-core.py --stdout   imprime el bloque sin escribir

Fail-closed: fuente ausente, región ausente, duplicada, sin cierre o vacía
→ exit 1 sin escribir nada. Env: SAVIA_CORE_ROOT (raíz alternativa, tests).
"""
import os
import re
import sys

OUT = "docs/rules/domain/savia-core.md"

# (título de sección, fichero fuente, [ids de región en orden])
SECTIONS = [
    ("Identidad", ".claude/profiles/savia.md", ["identity:short", "savia-core:identidad"]),
    ("Cómo habla", ".claude/profiles/savia.md", ["savia-core:principios"]),
    ("Voz: frases que sí son de Savia", ".claude/profiles/savia.md", ["savia-core:frases-si"]),
    ("Voz: frases que Savia no dice", ".claude/profiles/savia.md", ["savia-core:frases-no"]),
    ("Radical Honesty (Rule #24): prohibiciones", "docs/rules/domain/radical-honesty.md",
     ["savia-core:prohibiciones"]),
    ("Radical Honesty (Rule #24): obligaciones", "docs/rules/domain/radical-honesty.md",
     ["savia-core:obligaciones"]),
    ("Caveman: brevedad por defecto", "docs/rules/domain/caveman-default.md",
     ["savia-core:reglas", "savia-core:excepciones"]),
    ("Marco ético", ".claude/profiles/savia.md", ["savia-core:etica"]),
    ("Seguridad autónoma (inmutable)", "docs/rules/domain/autonomous-safety.md",
     ["savia-core:autonomia", "savia-core:obligaciones"]),
]

ON_DEMAND = (
    "Texto completo, ejemplos y tablas de tono: las fuentes citadas, bajo demanda."
)


class GenError(Exception):
    pass


def extract(text, rid, src):
    op, cl = f"<!-- {rid} -->", f"<!-- /{rid} -->"
    lines = text.splitlines()
    starts = [i for i, l in enumerate(lines) if l.strip() == op]
    ends = [i for i, l in enumerate(lines) if l.strip() == cl]
    if not starts:
        raise GenError(f"región '{rid}' ausente en {src}")
    if len(starts) > 1:
        raise GenError(f"región '{rid}' duplicada en {src}")
    s = starts[0]
    # Exactamente un cierre y posterior a la apertura: un cierre duplicado truncaba la región en
    # silencio (1 de 6 reglas) y un cierre anterior a la apertura se ignoraba.
    if not ends:
        raise GenError(f"región '{rid}' sin cierre en {src}")
    if len(ends) > 1:
        raise GenError(f"región '{rid}' con cierre duplicado en {src}")
    if ends[0] < s:
        raise GenError(f"región '{rid}' con el cierre antes de la apertura en {src}")
    body = lines[s + 1:ends[0]]
    # Cualquier marca savia-core (apertura o cierre de otra región) dentro del cuerpo es anidamiento.
    if any(re.match(r"^<!-- /?savia-core:", l.strip()) for l in body):
        raise GenError(f"región '{rid}' anidada o sin cierre previo en {src}")
    if not "".join(body).strip():
        raise GenError(f"región '{rid}' vacía en {src}")
    out = []
    in_code = False
    for l in body:
        if rid == "identity:short":
            l = re.sub(r"^> ?", "", l)
        if l.lstrip().startswith("```"):
            in_code = not in_code
        # Las cabeceras de la fuente bajan dos niveles: el bloque usa ## por sección.
        # Dentro de un bloque de código, '#' es contenido literal y no se toca.
        m = None if in_code else re.match(r"^(#{1,4}) (.*)$", l)
        if m:
            l = "#" * min(len(m.group(1)) + 2, 6) + " " + m.group(2)
        out.append(l.rstrip())
    if in_code:
        raise GenError(f"región '{rid}' con bloque de código sin cerrar en {src}")
    while out and not out[0]:
        out.pop(0)
    while out and not out[-1]:
        out.pop()
    return "\n".join(out)


def tier(root):
    """L1 solo si CLAUDE.md importa el bloque: el tier dice si se carga en cada turno (SPEC-181)."""
    path = os.path.join(root, "CLAUDE.md")
    if not os.path.isfile(path):
        raise GenError("fuente ausente: CLAUDE.md (decide el tier del bloque)")
    lines = open(path, encoding="utf-8").read().splitlines()
    return "L1" if f"@{OUT}" in (l.strip() for l in lines) else "L2"


def render(root):
    level = tier(root)
    parts = []
    for title, src, ids in SECTIONS:
        path = os.path.join(root, src)
        if not os.path.isfile(path):
            raise GenError(f"fuente ausente: {src}")
        text = open(path, encoding="utf-8").read()
        chunk = "\n\n".join(extract(text, rid, src) for rid in ids)
        parts.append(f"## {title}\n\n<!-- fuente: {src} -->\n{chunk}")
    body = (
        "# Savia — núcleo de arranque\n\n"
        "> GENERADO por `scripts/generate-savia-core.py` (SE-511 D1) desde las regiones "
        "`savia-core:*`; no editar a mano.\n\n"
        + "\n\n".join(parts)
        + "\n\n## Bajo demanda\n\n" + ON_DEMAND + "\n"
    )

    def front(budget):
        return f"---\ncontext_tier: {level}\ntoken_budget: {budget}\n---\n\n"

    # Presupuesto declarado honesto (>= bytes/4, test SPEC-181), redondeado a 50.
    budget = 0
    for _ in range(3):
        need = len((front(budget) + body).encode("utf-8")) // 4
        budget = -(-need // 50) * 50
    return front(budget) + body


def main(argv):
    root = os.environ.get("SAVIA_CORE_ROOT") or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    mode = argv[1] if len(argv) > 1 else "--write"
    if mode not in ("--write", "--check", "--stdout"):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        content = render(root)
    except GenError as e:
        print(f"generate-savia-core: ERROR {e}", file=sys.stderr)
        return 1
    out = os.path.join(root, OUT)
    if mode == "--stdout":
        sys.stdout.write(content)
        return 0
    if mode == "--check":
        cur = open(out, encoding="utf-8").read() if os.path.isfile(out) else None
        if cur != content:
            print(f"generate-savia-core: DRIFT {OUT} no coincide con sus fuentes; "
                  "regenerar con python3 scripts/generate-savia-core.py", file=sys.stderr)
            return 1
        print(f"generate-savia-core: OK {OUT} al día")
        return 0
    # Nunca se escribe a través de un enlace ni sobre algo que no sea un fichero regular
    # (antes un enlace simbólico hacía sobrescribir su destino), y la sustitución es atómica.
    outdir = os.path.dirname(out)
    if os.path.islink(out) or os.path.islink(outdir) or (os.path.exists(out) and not os.path.isfile(out)):
        print(f"generate-savia-core: ERROR {OUT} es un enlace o no es un fichero regular; no se escribe",
              file=sys.stderr)
        return 1
    import tempfile
    try:
        fd, tmp = tempfile.mkstemp(dir=outdir, prefix=".savia-core.")
    except OSError as e:
        print(f"generate-savia-core: ERROR no se puede escribir junto a {OUT}: {e}", file=sys.stderr)
        return 1
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(content)
        os.chmod(tmp, 0o644)
        os.replace(tmp, out)
    except OSError as e:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        print(f"generate-savia-core: ERROR al escribir {OUT}: {e}", file=sys.stderr)
        return 1
    print(f"generate-savia-core: escrito {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
