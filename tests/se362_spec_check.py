#!/usr/bin/env python3
"""SE-362 (enmienda 2026-12-01): comprobador de coherencia de la spec de tier 4 externo.

Uso: python3 -I tests/se362_spec_check.py <spec.md> [<raiz-repo>]
Exit 0 si es coherente; 1 con un motivo por línea en stderr; 2 si no se puede leer.

Cubre los hallazgos de la revisión independiente r1:
- P1-1: `is_core` implica tier 4. Toda ruta exacta del núcleo que el clasificador actual deja por
  debajo de tier 4 está nombrada en §E.7 como subida; no queda «en tiers 1-3, core: false» ni «sin
  cambios en el tier numérico» sin acotar; hay un AC con `opencode.json` sola → tier 4 núcleo.
- P2-1: todo fichero de `scripts/` que el ejecutor ejecuta, o carga con `source` (solo la parte que
  corre al cargarse, antes de su guarda `return 0`), está en la tabla del núcleo; `derived_canon.py`
  se nombra con su motivo si queda fuera.
- P2-2: `AGENTS.md` (regla de autoridad humana de OpenCode) está en la tabla del núcleo.
- P2-3: los principios éticos no se dan por no núcleo sin decisión de la operadora: quedan en el núcleo
  (fail-closed) y la pregunta figura en «Decisiones pendientes de la operadora».
- P2-4: si el deny de escritura en `~/.savia/merge-sprint/` no está versionado en `.claude/settings.json`,
  la fila de la credencial compartida de §E.6 lo declara requisito de instalación y su residuo cubre la
  máquina sin ese deny.
- P1: el OK externo solo sirve para el SHA exacto; cualquier cabeza movida requiere una revisión nueva.
Límite declarado: lo textual solo prueba que la regla está escrita, no que el código la cumpla.
"""
import fnmatch
import os
import re
import subprocess
import sys

ERR = []


def err(msg):
    ERR.append(msg)


def amendment(text):
    i = text.find("## Enmienda 2026-12-01")
    if i < 0:
        return ""
    j = text.find("\n## ", i + 1)
    return text[i:j if j > 0 else len(text)]


def section(text, title):
    i = text.find("### " + title)
    if i < 0:
        return ""
    j = text.find("\n### ", i + 1)
    return text[i:j if j > 0 else len(text)]


def core_rows(am):
    """{N: [rutas entre comillas invertidas]} de la tabla del núcleo."""
    rows = {}
    for line in am.splitlines():
        m = re.match(r"\|\s*(N\d+)\s*\|([^|]*)\|", line)
        if m:
            rows[m.group(1)] = re.findall(r"`([^`]+)`", m.group(2))
    return rows


def current_tier(root, path):
    try:
        out = subprocess.run(
            [sys.executable, "-I", os.path.join(root, "scripts/risk-tier.py"), "--diff", path, "--json"],
            cwd=root, capture_output=True, text=True, timeout=60)
        m = re.search(r'"tier"\s*:\s*(\d)', out.stdout)
        return int(m.group(1)) if m else None
    except (OSError, subprocess.SubprocessError):
        return None


def check_p1_1(am, root, rows):
    e2, e7, e8 = section(am, "E.2"), section(am, "E.7"), section(am, "E.8")
    if re.search(r"en tiers 1-3, `core: false`", e2):
        err("P1-1: §E.2 fija «en tiers 1-3, core: false»: contradice que el núcleo sea tier 4")
    if re.search(r"Sin cambios en el tier numérico\.", e7):
        err("P1-1: §E.7 dice «Sin cambios en el tier numérico» sin acotarlo a rutas no núcleo")
    if not re.search(r"`is_core`[^.\n]*⇒[^.\n]*tier[^.\n]*4", e2):
        err("P1-1: §E.2 no fija la regla explícita «is_core ⇒ tier 4»")
    rt = [l for l in e7.split("\n- ") if "scripts/risk-tier.py" in l.split(":")[0]]
    rt = rt[0] if rt else ""
    for n, paths in sorted(rows.items()):
        for p in paths:
            if any(c in p for c in "*{} ") or p.endswith("/") or not os.path.isfile(os.path.join(root, p)):
                continue
            t = current_tier(root, p)
            if t is None:
                err("P1-1: no se pudo clasificar %s" % p)
            elif t < 4 and "`%s`" % p not in rt:
                err("P1-1: %s (%s) es tier %d hoy y §E.7 no la sube a tier 4" % (p, n, t))
    if not re.search(r"\*\*AC-E\d+\w*\*\*[^\n]*`opencode\.json`[^\n]*sol[ao][^\n]*tier 4[^\n]*core true", e8):
        err("P1-1: falta el AC «opencode.json sola → tier 4, core true»")


def check_external_sha(am):
    e4 = section(am, "E.4 Requisitos acumulados de una PR tier 4 no núcleo")
    if not re.search(r"\*\*Cabeza movida\.\*\*[^\n]*OK externo solo vale para el SHA exacto revisado", e4, re.I):
        err("P1: §E.4 debe limitar el OK externo al SHA exacto revisado")
    if not re.search(r"cualquier cabeza nueva,\s*incluido un merge de `main`, exige un OK nuevo", e4, re.I):
        err("P1: §E.4 debe exigir un OK nuevo para cualquier cabeza, incluido un merge de main")
    if re.search(r"(?:vale|val[eé]|reutiliza|conserva|hereda)[^\n]{0,100}(?:equivalen|merge de `main`)[^\n]{0,100}OK externo", e4, re.I):
        err("P1: §E.4 permite conservar el OK externo por equivalencia")
    if re.search(r"equivalen[^\n]{0,100}OK externo sigue valiendo", am, re.I):
        err("P1: la spec afirma que la equivalencia conserva el OK externo")


def in_core(rows, path):
    pl = path.lower()
    for paths in rows.values():
        for p in paths:
            q = p.lower()
            if q == pl or (q.endswith("**") and pl.startswith(q[:-2])) or fnmatch.fnmatchcase(pl, q):
                return True
    return False


def executor_deps(root):
    """Ficheros de scripts/ que merge-sprint.sh ejecuta o carga, y lo que leen al cargarse."""
    deps, seen = set(), set()
    todo = ["scripts/merge-sprint.sh"]
    while todo:
        f = todo.pop()
        if f in seen:
            continue
        seen.add(f)
        try:
            body = open(os.path.join(root, f), encoding="utf-8").read()
        except OSError:
            err("P2-1: no se puede leer %s" % f)
            continue
        if f != "scripts/merge-sprint.sh":
            body = re.split(r'\n\[\[ "\$\{BASH_SOURCE\[0\]\}" == "\$0" \]\] \|\| return 0', body)[0]
            deps.update("scripts/" + x for x in re.findall(r"\bscripts/([\w.-]+\.txt)\b", body))
        used = set(re.findall(r"\$ROOT/scripts/([\w.-]+(?:/[\w.-]+)*)", body))
        # L13: path-contain.sh delega el borrado en safe_rmtree.py; es código que el ejecutor corre.
        used.update(re.findall(r"scripts/(lib/safe_rmtree\.py)", body))
        # Los gates reciben la raíz congelada o temporal como $2/$fr/$x; también son código
        # de gobernanza aunque el ejecutable no use la ruta literal bajo $ROOT.
        used.update(re.findall(r"\$[A-Za-z_][\w]*?/scripts/([\w.-]+(?:/[\w.-]+)*)", body))
        used.update(re.findall(r"\$\d+/scripts/([\w.-]+(?:/[\w.-]+)*)", body))
        for x in used:
            path = "scripts/" + x
            deps.add(path)
            if os.path.isfile(os.path.join(root, path)):
                todo.append(path)
        for x in re.findall(r'source "\$ROOT/scripts/([\w./-]+\.sh)"', body):
            todo.append("scripts/" + x)
    return deps


def check_p2_1(am, root, rows):
    for d in sorted(executor_deps(root)):
        if not in_core(rows, d):
            err("P2-1: el ejecutor usa %s y no está en la tabla del núcleo" % d)
    if not in_core(rows, "scripts/derived_canon.py") and "derived_canon.py" not in am:
        err("P2-1: derived_canon.py fuera del núcleo sin motivo escrito")


def check_merge_gates_core(rows):
    for path in ("scripts/confidentiality-scan.sh", "scripts/propuestas-index-gen.sh",
                 "scripts/roadmap.sh", "scripts/generate-blocklist.sh",
                 "scripts/confidentiality-allowlist.txt", "scripts/confidentiality-blocklist.txt"):
        if not in_core(rows, path):
            err("P2-1: gate %s no está en la tabla del núcleo" % path)


def check_p2_2(rows):
    if not in_core(rows, "AGENTS.md"):
        err("P2-2: AGENTS.md (autoridad humana en OpenCode) no está en la tabla del núcleo")


ETHICS = "docs/rules/domain/savia-ethical-principles.md"


def check_p2_3(am, rows):
    m = re.search(r"\*\*Tier 4 \(no núcleo\)\.\*\*(.*?)\n\n", am, re.S)
    if m and "savia-ethical-principles.md" in m.group(1):
        err("P2-3: los principios éticos figuran como tier 4 no núcleo sin decisión de la operadora")
    if not in_core(rows, ETHICS):
        err("P2-3: %s no está en el núcleo mientras la operadora no decida" % ETHICS)
    pend = section(am, "E.10 Decisiones pendientes de la operadora")
    if "savia-ethical-principles.md" not in pend:
        err("P2-3: falta la pregunta sobre los principios éticos en «Decisiones pendientes de la operadora»")


MS_DENY = "~/.savia/merge-sprint/"


def check_p2_4(am, root):
    try:
        st = open(os.path.join(root, ".claude/settings.json"), encoding="utf-8").read()
    except OSError:
        st = ""
    if MS_DENY in st:
        return
    row = [l for l in section(am, "E.6").splitlines() if l.startswith("| Credencial compartida")]
    if not row:
        err("P2-4: falta la fila «Credencial compartida» en §E.6")
        return
    cells = [c.strip() for c in row[0].strip().strip("|").split("|")]
    if len(cells) < 3:
        err("P2-4: la fila «Credencial compartida» de §E.6 no tiene tres columnas")
        return
    if "requisito de instalación" not in cells[1]:
        err("P2-4: el deny de %s no está versionado y §E.6 no lo declara requisito de instalación" % MS_DENY)
    if "sin ese deny" not in cells[2]:
        err("P2-4: el residuo de la credencial compartida no cubre la instalación sin ese deny")


def main():
    if len(sys.argv) < 2:
        print("uso: se362_spec_check.py <spec.md> [raiz]", file=sys.stderr)
        return 2
    spec_path = sys.argv[1]
    root = sys.argv[2] if len(sys.argv) > 2 else os.getcwd()
    try:
        text = open(spec_path, encoding="utf-8").read()
    except (OSError, UnicodeDecodeError) as e:
        print("no se puede leer: %s" % e, file=sys.stderr)
        return 2
    am = amendment(text)
    if not am:
        print("falta la sección «Enmienda 2026-12-01»", file=sys.stderr)
        return 1
    rows = core_rows(am)
    if not rows:
        err("no se encuentra la tabla del núcleo (filas N1..)")
    check_p1_1(am, root, rows)
    check_external_sha(am)
    check_p2_1(am, root, rows)
    check_merge_gates_core(rows)
    check_p2_2(rows)
    check_p2_3(am, rows)
    check_p2_4(am, root)
    for m in ERR:
        print(m, file=sys.stderr)
    return 1 if ERR else 0


if __name__ == "__main__":
    sys.exit(main())
