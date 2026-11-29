#!/usr/bin/env python3
"""SE-542: comprobador de coherencia de la spec de egreso controlado.

Uso: python3 -I tests/se542_spec_check.py <spec.md> [<raiz-repo>]
Exit 0 si es coherente; 1 con un motivo por línea en stderr; 2 si no se puede leer.

Cada motivo empieza por el hallazgo de la revisión que lo exige (P1-1 … P2-9, NOTA,
P6). Parte ejecutable: cada referencia `fichero:línea` existe y está en rango. Parte
textual: cada decisión pedida por la revisión está escrita en su sección, y las frases
falsas que la revisión señaló no vuelven. Límite declarado: lo textual prueba que la
decisión está escrita, no que el diseño sea correcto.
"""
import os
import re
import sys

ERR = []


def err(msg):
    ERR.append(msg)


def section(text, heading_re):
    """Cuerpo desde un encabezado (regex de línea) hasta el siguiente de igual o menor nivel."""
    m = re.search(r"^(#{2,4}) " + heading_re + r".*$", text, re.M)
    if not m:
        return ""
    level = len(m.group(1))
    rest = text[m.end():]
    end = re.search(r"^#{1,%d} " % level, rest, re.M)
    return rest[: end.start()] if end else rest


def need(body, phrase, tag, where):
    if phrase not in body:
        err("%s: falta en %s: %s" % (tag, where, phrase))


def main():
    if len(sys.argv) < 2:
        print("uso: se542_spec_check.py <spec.md> [raiz]", file=sys.stderr)
        return 2
    spec_path = sys.argv[1]
    root = sys.argv[2] if len(sys.argv) > 2 else os.getcwd()
    try:
        text = open(spec_path, encoding="utf-8").read()
    except (OSError, UnicodeDecodeError) as e:
        print("no se puede leer: %s" % e, file=sys.stderr)
        return 2

    fm = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not fm or not re.search(r"^status:\s*PROPOSED\s*$", fm.group(1), re.M):
        err("frontmatter: status debe seguir PROPOSED")

    # Referencias fichero:línea verificables (P1-1 y P1-4 citan código real).
    refs = re.findall(r"`((?:\.?[A-Za-z0-9_./-]+/)?[A-Za-z0-9_.-]+\.(?:sh|ts|json|py)):(\d+)(?:-(\d+))?`", text)
    real_root = os.path.realpath(root)
    for path, a, b in refs:
        full = os.path.realpath(os.path.join(root, path))
        if os.path.isabs(path) or os.path.commonpath([real_root, full]) != real_root:
            err("referencia fuera de la raíz del repo: %s" % path)
            continue
        if not os.path.isfile(full):
            err("referencia a fichero inexistente: %s" % path)
            continue
        n = sum(1 for _ in open(full, encoding="utf-8", errors="replace"))
        if int(b or a) > n:
            err("referencia fuera de rango: %s:%s (%d líneas)" % (path, b or a, n))

    d2 = section(text, r"D2 ")
    d3 = section(text, r"D3 ")
    d5 = section(text, r"D5 ")
    d6 = section(text, r"D6 ")
    d7 = section(text, r"D7 ")
    med = section(text, r"Medición")
    slices = section(text, r"Slices")
    acs = section(text, r"Criterios de aceptación")
    risks = section(text, r"Riesgos")

    # P1-1: punto de paso de todo push, residuo declarado y caso de guion en el corpus.
    need(d3, "`pre-push`", "P1-1", "D3")
    need(d3, "core.hooksPath", "P1-1", "D3")
    need(d3, "ruleset", "P1-1", "D3")
    need(d3, "`scripts/push-pr.sh:152`", "P1-1", "D3")
    need(risks, "**Residuo declarado: texto de PR puesto desde un guion.**", "P1-1", "Riesgos")
    need(text, "orden dentro de un guion escrito con Write", "P1-1", "corpus/AC")
    if not re.search(r"^\| AC-\d+ \|[^\n]*guion escrito con Write", acs, re.M):
        err("P1-1: ningún AC cubre la orden dentro de un guion escrito con Write")

    # P1-2: URL de origin canonizada; caso de remoto renombrado.
    need(d2, "nameWithOwner", "P1-2", "D2")
    need(d5, "aliases:", "P1-2", "D5")
    need(d6, "remoto renombrado", "P1-2", "D6")
    if not re.search(r"^\| AC-\d+ \|[^\n]*remoto renombrado", acs, re.M):
        err("P1-2: ningún AC cubre el remoto renombrado")

    # P1-3: allow-once con AC propio y TDD cruzado.
    ao = re.search(r"^\| AC-\d+ \|[^\n]*allow-once[^\n]*$", acs, re.M)
    aol = ao.group(0) if ao else ""
    if not ao:
        err("P1-3: ningún AC prueba allow-once")
    for p in ("sin firma", "firma ajena", "ya usada", "más de una hora",
              "`b.ejemplo.net`", "`ejemplo.net.evil`", "dos proveedores"):
        if p not in aol:
            err("P1-3: el AC de allow-once no cubre: %s" % p)

    # P1-4: la atribución falsa no vuelve; la normalización de envoltorios es trabajo nuevo.
    if re.search(r"normalización que ya usa `operator-grant\.sh guard` \([^)]*envoltorios", text):
        err("P1-4: atribuye a operator-grant.sh guard la normalización de envoltorios")
    need(d2, "`scripts/operator-grant.sh:418-422`", "P1-4", "D2")
    need(d2, "no quita envoltorios", "P1-4", "D2")
    need(slices, "normalización de envoltorios", "P1-4", "Slices (S2)")

    # P2-1: qué es «la lista» y qué pasa en cada ausencia, sin contradicción.
    lista = section(text, r"Qué es «la lista»")
    if not lista:
        err("P2-1: falta la subsección «Qué es «la lista»»")
    for p in ("`config/egress-allow.example.yaml` ausente o ilegible",
              "`~/.savia/egress.yaml` ausente",
              "`~/.savia/egress.yaml` presente pero ilegible"):
        need(lista, p, "P2-1", "la lista")
    if "lista ilegible o inexistente → bloqueo de toda orden con red" in text:
        err("P2-1: D2 conserva la regla que contradice a D5")
    if re.search(r"^\| AC-7 \|[^\n]*ilegible o ausente en modo autónomo → toda orden con red bloquea", acs, re.M):
        err("P2-1: AC-7 conserva la redacción ambigua")

    # P2-2: grant de merge por PR.
    need(d2, "--resource pr:<n>", "P2-2", "D2.4")
    if re.search(r"`operator-grant\.sh check --scope merge`", text):
        err("P2-2: consulta el grant de merge sin --resource")
    if not re.search(r"^\| AC-\d+ \|[^\n]*grant[^\n]*PR 5[^\n]*PR 1", acs, re.M):
        err("P2-2: ningún AC cubre el grant de otra PR")

    # P2-3: medida de la regex de rama y patrones adicionales.
    need(d3, "2 de las 437", "P2-3", "D3.2")
    need(d3, "branch_patterns", "P2-3", "D3.2")

    # P2-4: fetch de un remoto ya configurado.
    need(d2, "remoto ya configurado", "P2-4", "D2.2")
    need(d6, "`git fetch <remoto ya configurado>`", "P2-4", "D6")

    # P2-5: control positivo del mapa.
    need(d6, "`curl https://pypi.org/simple/x`", "P2-5", "D6")

    # P2-6: medición reproducible.
    need(med, "scripts/egress-measure.py", "P2-6", "Medición")
    need(slices, "scripts/egress-measure.py", "P2-6", "Slices (S0)")

    # P2-7: ruido de D2.5 medido.
    need(slices, "ruido de D2.5", "P2-7", "Slices (S0)")
    if not re.search(r"^\| AC-1 \|[^\n]*ruido de D2\.5", acs, re.M):
        err("P2-7: AC-1 no exige el ruido de D2.5")

    # P2-8: nada de specs no fusionadas.
    if "SE-540" in text:
        err("P2-8: cita SE-540, que no está fusionada ni en related_specs")
    need(d7, "config/operator-grant-signers", "P2-8", "D7")

    # NOTA de la revisión: AC-1 comprueba que Claude Code reconoce cada clave.
    if not re.search(r"^\| AC-1 \|[^\n]*reconoce cada clave", acs, re.M):
        err("NOTA: AC-1 no exige comprobar que Claude Code reconoce cada clave")

    # P6: D3.2 limita el canal de la rama, no lo cierra.
    if "Cierra el canal de P6" in text:
        err("P6: D3.2 dice cerrar el canal de P6; una rama en hex cumple la forma")

    # P2-9: sin nombres operativos internos en los ficheros públicos de SE-542.
    banned = re.compile(r"(?<!\w)que" + r"ma(?!\w)|runs/" + r"que", re.I)
    files = [(os.path.basename(spec_path), text)]
    for f in ("CHANGELOG.d/egreso-controlado-20261128.md",
              "docs/propuestas/LOG.d/SE-542-PROPOSED.md",
              "docs/propuestas/planning.d/SE-542.json"):
        try:
            files.append((os.path.basename(f), open(os.path.join(root, f), encoding="utf-8").read()))
        except (OSError, UnicodeDecodeError) as e:
            err("P2-9: %s ausente o ilegible: %s" % (f, type(e).__name__))
    for name, body in files:
        for n, line in enumerate(body.splitlines(), 1):
            if banned.search(line):
                err("P2-9: %s línea %d con nombre operativo interno" % (name, n))

    for m in ERR:
        print(m, file=sys.stderr)
    return 1 if ERR else 0


if __name__ == "__main__":
    sys.exit(main())
