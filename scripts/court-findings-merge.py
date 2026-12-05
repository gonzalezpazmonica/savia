#!/usr/bin/env python3
"""Fusión sin pérdida de hallazgos duplicados del tribunal de revisión.

Antes de agregar los hallazgos de varios jueces se agrupan por la clave de
instancia (familia, fichero, línea) y, además, deben coincidir fuente, control
y sumidero. Cada grupo de 2+ sale como un único hallazgo que:
  - conserva todos los identificadores (`ids`), jueces (`judges`) y ubicaciones
    (`locations`, "fichero:línea");
  - toma la gravedad MÁS ALTA y la confianza MÁS BAJA declarada (nunca rebaja
    la gravedad). Confianza: low/medium/high o numérica; no se mezclan tipos.
Además conserva el veredicto tripartito: `disposition` con precedencia
confirmed > needs_review > not_actionable (nunca se rebaja un confirmed),
`path` del primero que lo lleve, `proof_gaps` unidos y, en `merged_from`, la
prueba y descripción de cada id (counter_evidence, path, proof_gaps,
description, suggestion).
Atribución: los campos principales (id, judge, category, owasp_ref, description,
auto_fixable) salen del hallazgo de mayor gravedad (security gana el empate) y
`merged_from` guarda juez, gravedad, categoría, owasp_ref y auto_fixable de cada
id, para que el veto de security se evalúe sobre su propia gravedad. Un
`confirmed` fusionado no lleva `proof_gaps` arriba (quedan en `merged_from`).
Familia común entre jueces: FAMILY_MAP agrupa categorías equivalentes de
jueces distintos (p. ej. validation de security y edge-case de correctness);
las categorías sin equivalencia declarada solo se fusionan dentro del mismo
nombre.
Hallazgos sin duplicado salen intactos. Ficheros distintos nunca se fusionan.
Un hallazgo con `line: null` (p. ej. missing-criteria de spec-judge) no es
fusionable: sale intacto con un aviso en stderr y el tribunal sigue. La clave
`line` ausente sigue siendo entrada rota.

Entrada: lista o {"findings": [...]} en JSON o YAML (el formato real de los
jueces del tribunal es YAML). Cada hallazgo exige id, file, line, severity y
una familia: `family`, o si falta, `category` (el campo que sí emiten los
jueces). `confidence` es opcional (los jueces no la emiten): si se declara en
algún hallazgo del grupo, se toma la mínima declarada; si en ninguno, la
salida no la lleva. source/control/sink son opcionales (ausente = vacío). Si el
informe lleva `judge` en la raíz, cada hallazgo lo hereda. Una entrada vacía o
rota NO sale en silencio: error y exit 3.

Uso: court-findings-merge.py [informe ...]   (sin argumento lee stdin)
  Con varios informes (uno por juez) salen combinados en un único
  {"findings": [...]} y la fusión actúa entre jueces.
Variable: COURT_FINDINGS_MERGE=off devuelve la entrada sin tocar (como antes);
  con varios informes los combina en un único JSON válido, sin fusionar.
Salida: JSON en stdout, misma forma que la entrada. Exit 0 ok, 3 entrada rota.

Idea adaptada de openai/codex-security (Apache-2.0); reimplementada, sin
dependencias de ese proyecto.
"""
import json
import os
import sys

SEVERITY = {"info": 0, "low": 1, "medium": 2, "high": 3, "critical": 4}
CONF_WORDS = {"low": 0, "medium": 1, "high": 2}
REQUIRED = ("id", "file", "line", "severity")
DISP_RANK = {"confirmed": 2, "needs_review": 1, "not_actionable": 0}
ATTR_KEYS = ("judge", "severity", "category", "owasp_ref", "auto_fixable")
PROOF_KEYS = ("disposition", "counter_evidence", "path", "proof_gaps", "description", "suggestion")
# categoría de juez -> familia común (equivalencias entre jueces distintos)
FAMILY_MAP = {
    "validation": "input-validation", "edge-case": "input-validation",
    "error-handling": "error-handling", "silent-failure": "error-handling",
    "complexity": "complexity", "nesting": "complexity", "over-engineering": "complexity",
}


class BadInput(Exception):
    pass


def norm_file(f):
    f = str(f).strip()
    while f.startswith("./"):
        f = f[2:]
    return f


def check(f, i):
    if not isinstance(f, dict):
        raise BadInput(f"hallazgo #{i + 1}: no es un objeto")
    for k in REQUIRED:
        if k == "line" and k in f and f[k] is None:
            continue  # línea desconocida: hallazgo no fusionable, no entrada rota
        if k not in f or f[k] in (None, ""):
            raise BadInput(f"hallazgo #{i + 1} ({f.get('id', '?')}): falta el campo '{k}'")
    if family(f) == "":
        raise BadInput(f"hallazgo #{i + 1} ({f['id']}): falta el campo 'family' (o 'category')")
    if not isinstance(f["severity"], str) or f["severity"] not in SEVERITY:
        raise BadInput(f"hallazgo #{i + 1} ({f['id']}): severity '{f['severity']}' desconocida")
    c = f.get("confidence")
    if c is None:
        return
    if isinstance(c, bool) or not (isinstance(c, (int, float)) or (isinstance(c, str) and c in CONF_WORDS)):
        raise BadInput(f"hallazgo #{i + 1} ({f['id']}): confidence '{c}' desconocida")


def family(f):
    if f.get("family") not in (None, ""):
        return str(f["family"])
    c = f.get("category")
    if c not in (None, ""):
        return FAMILY_MAP.get(str(c), str(c))
    return ""


def key(f, n=0):
    if f["line"] is None:
        return ("__sin_linea__", n)
    return (family(f), norm_file(f["file"]), str(f["line"]),
            str(f.get("source", "")), str(f.get("control", "")), str(f.get("sink", "")))


def path_sig(f):
    """Ruta de evidencia (source, control, sink) del formato de los jueces; None
    si el hallazgo no lleva ruta (not_actionable / needs_review sin prueba)."""
    p = f.get("path")
    if not isinstance(p, dict) or not any(p.get(k) for k in ("source", "control", "sink")):
        return None
    return tuple(json.dumps(p.get(k), sort_keys=True, ensure_ascii=False)
                 for k in ("source", "control", "sink"))


def split_by_path(group):
    """Rutas de evidencia distintas no se fusionan; los hallazgos sin ruta se
    unen al primer subgrupo."""
    subs = {}
    for g in group:
        sig = path_sig(g)
        if sig is not None:
            subs.setdefault(sig, []).append(g)
    if len(subs) < 2:
        return [group]
    parts = list(subs.values())
    parts[0] = parts[0] + [g for g in group if path_sig(g) is None]
    return parts


def conf_rank(c, group_id):
    return c if isinstance(c, (int, float)) else CONF_WORDS[c]


def merge_group(group):
    first = group[0]
    confs = [g["confidence"] for g in group if g.get("confidence") is not None]
    kinds = {isinstance(c, (int, float)) for c in confs}
    if len(kinds) > 1:
        raise BadInput(f"{first['id']}: confidence de tipos mezclados (palabra y número) en un grupo fusionable")
    ids, judges = [], []
    for g in group:
        if g["id"] not in ids:
            ids.append(g["id"])
        j = g.get("judge")
        if j and j not in judges:
            judges.append(j)
    top = max(group, key=lambda g: DISP_RANK.get(g.get("disposition"), -1))
    # principal = mayor gravedad; en empate gana security-judge, después el primero
    lead = max(group, key=lambda g: (SEVERITY[g["severity"]], g.get("judge") == "security-judge"))
    merged = dict(lead)
    if top.get("disposition") is not None:
        for k in ("disposition", "counter_evidence", "path"):
            merged.pop(k, None)
            if top.get(k) is not None:
                merged[k] = top[k]
    if "path" not in merged:
        withpath = next((g["path"] for g in group if g.get("path")), None)
        if withpath is not None:
            merged["path"] = withpath
    gaps = []
    for g in group:
        for gap in g.get("proof_gaps") or []:
            if gap not in gaps:
                gaps.append(gap)
    merged.pop("proof_gaps", None)
    if gaps and merged.get("disposition") != "confirmed":
        merged["proof_gaps"] = gaps  # un confirmed no lleva huecos arriba; quedan en merged_from
    merged["merged_from"] = [
        dict({"id": g["id"]}, **{k: g[k] for k in ATTR_KEYS + PROOF_KEYS
                                 if g.get(k) not in (None, "", [])})
        for g in group]
    merged["file"] = norm_file(first["file"])
    merged["ids"] = ids
    merged["judges"] = judges
    merged["locations"] = [f"{merged['file']}:{first['line']}"]
    merged["severity"] = max((g["severity"] for g in group), key=SEVERITY.__getitem__)
    if confs:
        merged["confidence"] = min(confs, key=lambda c: conf_rank(c, first["id"]))
    return merged


def merge(findings):
    for i, f in enumerate(findings):
        check(f, i)
    groups = {}
    for f in findings:
        if f["line"] is None:
            print(f"aviso: {f['id']} sin línea; no se fusiona", file=sys.stderr)
    for n, f in enumerate(findings):
        groups.setdefault(key(f, n), []).append(f)
    out, done = [], set()
    for n, f in enumerate(findings):  # conserva el orden de primera aparición
        k = key(f, n)
        if k in done:
            continue
        done.add(k)
        for g in split_by_path(groups[k]):
            out.append(g[0] if len(g) == 1 else merge_group(g))
    return out


def parse(text):
    try:
        return json.loads(text)
    except json.JSONDecodeError as exc_json:
        try:
            import yaml
        except ImportError:
            raise BadInput(f"JSON ilegible ({exc_json}) y PyYAML no está disponible para YAML")
        try:
            return yaml.safe_load(text)
        except yaml.YAMLError as exc:
            raise BadInput(f"ni JSON ni YAML legible: {exc}")


def load_findings(data):
    """Devuelve (lista de hallazgos, forma de salida). Hereda `judge` de la raíz."""
    if isinstance(data, list):
        return data, None
    if isinstance(data, dict) and isinstance(data.get("findings"), list):
        fs = data["findings"]
        j = data.get("judge")
        if j:
            fs = [dict(f, judge=f.get("judge") or j) if isinstance(f, dict) else f for f in fs]
        return fs, data
    raise BadInput("la entrada no es una lista ni un objeto con 'findings'")


def main(argv):
    paths = argv[1:]
    try:
        texts = [open(p, encoding="utf-8").read() for p in paths] if paths else [sys.stdin.read()]
    except OSError as exc:
        print(json.dumps({"error": f"no se puede leer la entrada: {exc}"}))
        return 3
    if os.environ.get("COURT_FINDINGS_MERGE", "on").lower() == "off":
        if len(texts) == 1:
            sys.stdout.write(texts[0])
            return 0
        try:
            allf = []
            for text in texts:
                allf += load_findings(parse(text))[0]
        except BadInput as exc:
            print(json.dumps({"error": str(exc)}, ensure_ascii=False))
            return 3
        print(json.dumps({"findings": allf}, ensure_ascii=False))
        return 0
    try:
        findings, shape = [], None
        for text in texts:
            if not text.strip():
                raise BadInput("entrada vacía")
            fs, sh = load_findings(parse(text))
            findings += fs
            shape = sh if shape is None else shape
        merged = merge(findings)
        if len(texts) == 1 and shape is None:
            result = merged
        elif len(texts) == 1:
            result = dict(shape)
            result["findings"] = merged
        else:
            result = {"findings": merged}
    except BadInput as exc:
        print(json.dumps({"error": str(exc)}, ensure_ascii=False))
        return 3
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
