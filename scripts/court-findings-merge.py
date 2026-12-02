#!/usr/bin/env python3
"""Fusión sin pérdida de hallazgos duplicados del tribunal de revisión.

Antes de agregar los hallazgos de varios jueces se agrupan por la clave de
instancia (familia, fichero, línea) y, además, deben coincidir fuente, control
y sumidero. Cada grupo de 2+ sale como un único hallazgo que:
  - conserva todos los identificadores (`ids`), jueces (`judges`) y ubicaciones
    (`locations`, "fichero:línea");
  - toma la gravedad MÁS ALTA y la confianza MÁS BAJA declarada (nunca rebaja
    la gravedad). Confianza: low/medium/high o numérica; no se mezclan tipos.
Hallazgos sin duplicado salen intactos. Ficheros distintos nunca se fusionan.

Entrada: lista JSON o {"findings": [...]}. Cada hallazgo exige id, family,
file, line, severity y confidence; source/control/sink son opcionales (ausente
= vacío). Una entrada vacía o rota NO sale en silencio: error y exit 3.

Uso: court-findings-merge.py [informe.json]   (sin argumento lee stdin)
Variable: COURT_FINDINGS_MERGE=off devuelve la entrada sin tocar (como antes).
Salida: JSON en stdout, misma forma que la entrada. Exit 0 ok, 3 entrada rota.

Idea adaptada de openai/codex-security (Apache-2.0); reimplementada, sin
dependencias de ese proyecto.
"""
import json
import os
import sys

SEVERITY = {"info": 0, "low": 1, "medium": 2, "high": 3, "critical": 4}
CONF_WORDS = {"low": 0, "medium": 1, "high": 2}
REQUIRED = ("id", "family", "file", "line", "severity", "confidence")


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
        if k not in f or f[k] in (None, ""):
            raise BadInput(f"hallazgo #{i + 1} ({f.get('id', '?')}): falta el campo '{k}'")
    if f["severity"] not in SEVERITY:
        raise BadInput(f"hallazgo #{i + 1} ({f['id']}): severity '{f['severity']}' desconocida")
    c = f["confidence"]
    if isinstance(c, bool) or not (isinstance(c, (int, float)) or c in CONF_WORDS):
        raise BadInput(f"hallazgo #{i + 1} ({f['id']}): confidence '{c}' desconocida")


def key(f):
    return (str(f["family"]), norm_file(f["file"]), str(f["line"]),
            str(f.get("source", "")), str(f.get("control", "")), str(f.get("sink", "")))


def conf_rank(c, group_id):
    return c if isinstance(c, (int, float)) else CONF_WORDS[c]


def merge_group(group):
    first = group[0]
    kinds = {isinstance(g["confidence"], (int, float)) for g in group}
    if len(kinds) > 1:
        raise BadInput(f"{first['id']}: confidence de tipos mezclados (palabra y número) en un grupo fusionable")
    ids, judges = [], []
    for g in group:
        if g["id"] not in ids:
            ids.append(g["id"])
        j = g.get("judge")
        if j and j not in judges:
            judges.append(j)
    merged = dict(first)
    merged["file"] = norm_file(first["file"])
    merged["ids"] = ids
    merged["judges"] = judges
    merged["locations"] = [f"{merged['file']}:{first['line']}"]
    merged["severity"] = max((g["severity"] for g in group), key=SEVERITY.__getitem__)
    merged["confidence"] = min((g["confidence"] for g in group), key=lambda c: conf_rank(c, first["id"]))
    return merged


def merge(findings):
    for i, f in enumerate(findings):
        check(f, i)
    groups = {}
    for f in findings:
        groups.setdefault(key(f), []).append(f)
    out, done = [], set()
    for f in findings:  # conserva el orden de primera aparición
        k = key(f)
        if k in done:
            continue
        done.add(k)
        g = groups[k]
        out.append(g[0] if len(g) == 1 else merge_group(g))
    return out


def main(argv):
    try:
        text = open(argv[1], encoding="utf-8").read() if len(argv) > 1 else sys.stdin.read()
    except OSError as exc:
        print(json.dumps({"error": f"no se puede leer la entrada: {exc}"}))
        return 3
    if os.environ.get("COURT_FINDINGS_MERGE", "on").lower() == "off":
        sys.stdout.write(text)
        return 0
    try:
        if not text.strip():
            raise BadInput("entrada vacía")
        try:
            data = json.loads(text)
        except json.JSONDecodeError as exc:
            raise BadInput(f"JSON ilegible: {exc}")
        if isinstance(data, list):
            result = merge(data)
        elif isinstance(data, dict) and isinstance(data.get("findings"), list):
            result = dict(data)
            result["findings"] = merge(data["findings"])
        else:
            raise BadInput("la entrada no es una lista ni un objeto con 'findings'")
    except BadInput as exc:
        print(json.dumps({"error": str(exc)}, ensure_ascii=False))
        return 3
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
