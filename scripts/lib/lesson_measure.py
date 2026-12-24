#!/usr/bin/env python3
"""SE-473 S0: medicion de solo lectura de los almacenes de lecciones.

Invocado por `scripts/lesson-pipeline.sh measure`. Salida: JSON determinista con
recuentos; no emite contenido de lecciones ni rutas. Un almacen ausente se
informa como tal (nunca como 0 %). Exit: 0 ok, 2 uso, 4 algun dato ilegible.

Activa: LP con `lifecycle: active`; instinto sin `enabled: false`; todo .md de
primer nivel de lesson-pipeline; CRIT con `provenance: human_authored`.
Plasticidad (D3): activas cuyo evidence_hash, evidence_refs, refuted_by o seccion
`## Evidencia` cambio entre versiones del historial git. El texto reescrito se
cuenta aparte; con historial incompleto (clon superficial, version ilegible) la
activa cuenta como sin historial. No mide la evidencia nueva registrada como otra leccion.
"""
import argparse
import json
import os
import random
import re
import subprocess
import sys
from pathlib import Path

VACIOS = ("", "null", "~")
FECHAS = ("date", "created_utc", "created", "autorizado_utc")
CLAVE = re.compile(r"""(?:"[^"]*"|'[^']*'|[^"'\[\]{}:]+):(?:[ \t]+|$)""")


def strip_comment(text):
    """Quita el comentario YAML; una almohadilla entre comillas no lo es."""
    quote = ""
    for i, ch in enumerate(text):
        if quote:
            quote = "" if ch == quote else quote
        elif ch in "\"'" and (i == 0 or text[i - 1] in " \t[{,:"):
            quote = ch
        elif ch == "#" and (i == 0 or text[i - 1] in " \t"):
            return text[:i].rstrip()
    return text.rstrip()


def scalar(value):
    """El valor sin comillas, o "" si no dice nada (null, [ ], [''], {k: ~})."""
    value = value.strip()
    if len(value) > 1 and value[0] == value[-1] and value[0] in "\"'":
        value = value[1:-1].strip()
    if value[:1] + value[-1:] in ("[]", "{}"):
        return value if any(map(content, value[1:-1].split(","))) else ""
    return "" if value.lower() in VACIOS else value


def content(item):
    """Lo que aporta un elemento de lista o un par clave: valor."""
    item = item.strip()
    while item == "-" or item.startswith("- "):
        item = item[1:].lstrip()
    key = CLAVE.match(item)
    return scalar(item[key.end():] if key else item)


def depth(line):
    return len(line) - len(line.lstrip())


def children(lines, i, indent):
    """Lineas que cuelgan de lines[i], incluida la lista a su misma altura."""
    block = []
    for child in lines[i + 1:]:
        s = child.strip()
        if not s:
            continue
        item = depth(child) == indent and (s == "-" or s.startswith("- "))
        if depth(child) <= indent and not item and not s.startswith("#"):
            break
        block.append(child)
    return block


def field(meta, name):
    """Valor de `name` al nivel de la entidad, incluido su bloque sangrado."""
    lines = meta.splitlines()
    for i, line in enumerate(lines):
        if re.match(r"entity:[ \t]*(?:#.*)?$", line):
            lines = children(lines, i, 0)
            break
    level = next((depth(x) for x in lines if re.match(r"[ \t]*[^\s#-][^:]*:", x)), 0)
    for i, line in enumerate(lines):
        m = re.match(r"[ \t]*" + name + r":(?:[ \t]+(.*))?$", line.rstrip())
        if not m or depth(line) != level:
            continue
        value = strip_comment((m.group(1) or "").strip())
        if re.match(r"[|>][-+0-9]*$", value):  # bloque literal: todo es texto
            return "\n".join(x.strip() for x in children(lines, i, level))
        if value:
            return scalar(value)
        kept = (strip_comment(x.strip()) for x in children(lines, i, level))
        return "\n".join(x for x in kept if content(x))
    return ""


def frontmatter(text):
    m = re.match(r"---[ \t]*\n(.*?)\n---[ \t]*(?:\n|$)(.*)", text, re.S)
    return (m.group(1), m.group(2)) if m else None


def lesson(key, meta, active, path=None):
    return {
        "id": key,
        "activa": active,
        "inferred": field(meta, "provenance") == "INFERRED",
        "scope": bool(field(meta, "scope")),
        "evidence_refs": bool(field(meta, "evidence_refs")),
        "fecha": any(re.match(r"[\"']?\d{4}-\d{2}-\d{2}", field(meta, k)) for k in FECHAS),
        "path": path,
    }


def markdown_store(directory, is_active):
    if not directory.is_dir():
        return None, 0
    rows, bad = [], 0
    for path in sorted(directory.glob("*.md")):
        try:
            parts = frontmatter(path.read_text(encoding="utf-8"))
        except (OSError, UnicodeError):
            parts = None
        if parts is None:
            bad += 1
            continue
        rows.append(lesson(path.stem, parts[0], is_active(parts[0]), path))
    return rows, bad


def instinct_store(path):
    if not path.is_file():
        return None, 0
    entries = json.loads(path.read_text(encoding="utf-8"))
    entries = entries.get("entries", entries.get("instincts")) if isinstance(entries, dict) else entries
    if not isinstance(entries, list):
        raise ValueError("registro de instintos sin lista")
    rows = []
    for i, item in enumerate(entries):
        # Todo como JSON: un texto multilinea no puede inyectar otras claves.
        meta = "\n".join(f"{k}: {json.dumps(v)}" for k, v in item.items())
        rows.append(lesson(str(item.get("id", i)), meta, item.get("enabled") is not False))
    return rows, 0


def criterio_store(path):
    if not path.is_file():
        return None, 0
    text = path.read_text(encoding="utf-8")
    heads = list(re.finditer(r"(?m)^(CRIT-\d{3}) —[^\n]*$", text))
    rows = []
    for i, head in enumerate(heads):
        block = text[head.end():heads[i + 1].start() if i + 1 < len(heads) else len(text)]
        rows.append(lesson(head.group(1), block,
                           field(block, "provenance") == "human_authored"))
    return rows, 0


def pct(part, total):
    return round(100 * part / total, 2) if total else None


def summary(rows, bad):
    if rows is None:
        return {"estado": "ausente"}
    active = [r for r in rows if r["activa"]]
    out = {"estado": "medido", "total": len(rows), "activas": len(active), "ilegibles": bad}
    out["inferred"] = sum(r["inferred"] for r in rows)
    for key in ("scope", "evidence_refs", "fecha"):
        out["pct_sin_" + key] = pct(sum(not r[key] for r in active), len(active))
    return out


def git(directory, *args):
    env = {k: v for k, v in os.environ.items()
           if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")}
    try:
        run = subprocess.run(["git", "-C", str(directory), *args], env=env,
                             capture_output=True, encoding="utf-8", errors="replace")
    except OSError:
        return None
    return run.stdout if run.returncode == 0 else None


def identity(text):
    parts = frontmatter(text)
    return field(parts[0], "id") if parts else ""


def versions(path):
    """Versiones de la nota; [] si el historial falta o no esta entero."""
    here = path.parent
    if git(here, "rev-parse", "--is-shallow-repository") != "false\n":
        return []
    log = git(here, "-c", "core.quotePath=false", "log", "--follow", "--name-status",
              "--format=%x01%H", "--", path.name)
    if not log:
        return []
    texts = [path.read_text(encoding="utf-8")]
    own = identity(texts[0])
    for entry in log.split("\x01")[1:]:
        sha, *changes = [x for x in entry.split("\n") if x]
        for change in changes:
            status, *names = change.split("\t")
            if status == "D":
                continue
            old = git(here, "show", f"{sha}:{names[-1]}")
            # Ilegible, o `--follow` salto a otra leccion parecida: no se sabe.
            if old is None or (own and identity(old) not in ("", own)):
                return []
            texts.append(old)
            if status.startswith("C"):  # nacio como copia: lo anterior no es suyo
                return texts
    return texts


def signature(text):
    meta, body = frontmatter(text) or ("", text)
    evidence = tuple(field(meta, k) for k in ("evidence_hash", "evidence_refs", "refuted_by"))
    # Las propuestas guardan sus casos en el cuerpo, no en el frontmatter.
    cases = re.findall(r"(?ms)^## Evidencia[ \t]*\n(.*?)(?=^## |\Z)", body)
    evidence += (" ".join(" ".join(cases).split()),)
    prose = re.findall(r"(?ms)^## (?:Diagnóstico|Cambio propuesto)\n(.*?)(?=^## |\Z)", body)
    return evidence, " ".join(" ".join(prose).split())


def plasticity(active):
    known = updated = rewritten = 0
    for row in active:
        history = versions(row["path"]) if row["path"] else []
        if not history:
            continue
        known += 1
        evidence, prose = zip(*map(signature, history))
        if len(set(evidence)) > 1:
            updated += 1
        elif len(set(prose)) > 1:
            rewritten += 1
    return {"activas_con_historial": known, "activas_sin_historial": len(active) - known,
            "evidencia_actualizada": updated if known else None,
            "solo_texto_reescrito": rewritten if known else None,
            # El generador crea otra LP por cada evidence_hash: ese caso no se ve aqui.
            "no_medido": ["evidencia_registrada_como_otra_leccion"]}


def main():
    ap = argparse.ArgumentParser(prog="lesson-pipeline.sh measure")
    ap.add_argument("--root", required=True)
    ap.add_argument("--vault", default=os.environ.get("SCL_VAULT_DIR"))
    ap.add_argument("--lessons-dir", default=os.environ.get("LESSONS_DIR"))
    ap.add_argument("--sample", type=int, default=10)
    ap.add_argument("--seed", type=int, default=473)
    args = ap.parse_args()
    root = Path(args.root)
    if not root.is_dir() or args.sample < 0:
        ap.error("--root debe ser un directorio y --sample no puede ser negativo")
    vault = Path(args.vault) if args.vault else root / "vaults/SaviaLearning"

    def lp_active(meta):
        return field(meta, "lifecycle") == "active"

    loaders = {
        "savialearning": lambda: markdown_store(vault / "learning", lp_active),
        "propuestas": lambda: markdown_store(root / "docs/learning-proposals", lp_active),
        "lesson_pipeline": lambda: markdown_store(
            Path(args.lessons_dir) if args.lessons_dir else root / "output/lessons",
            lambda meta: True),
        "instintos": lambda: instinct_store(root / ".claude/instincts/registry.json"),
        "criterio": lambda: criterio_store(root / "CRITERIO.md"),
    }
    stores, unique, unreadable = {}, {}, False
    for name, load in loaders.items():
        try:
            rows, bad = load()
        except (OSError, UnicodeError, ValueError, AttributeError):
            stores[name], unreadable = {"estado": "ilegible"}, True
            continue
        stores[name] = summary(rows, bad)
        unreadable = unreadable or bad > 0
        if name == "criterio":  # reglas, no lecciones: fuera del total unico
            continue
        kind = "lp" if name in ("savialearning", "propuestas") else name
        for row in rows or []:
            unique.setdefault((kind, row["id"]), row)  # la cupula manda sobre la copia

    active = [unique[k] for k in sorted(unique) if unique[k]["activa"]]
    ids = [r["id"] for r in active]
    print(json.dumps({
        "almacenes": stores,
        "activas_unicas": len(active),
        "pct_con_scope_y_evidencia": pct(
            sum(r["scope"] and r["evidence_refs"] for r in active), len(active)),
        "plasticidad": plasticity(active),
        "semilla": args.seed,
        "muestra": random.Random(args.seed).sample(ids, min(args.sample, len(ids))),
        "muestra_insuficiente": len(ids) < args.sample,
    }, ensure_ascii=False, sort_keys=True, indent=2))
    return 4 if unreadable else 0


if __name__ == "__main__":
    sys.exit(main())
