#!/usr/bin/env python3
"""SE-560 S1 — validador del golden set de revisoras. Solo lectura.

Uso: reviewer-golden-validate.py [--dir DIR] [--permitir-vacio]   (por defecto tests/golden/reviewer-golden)
Con cero casos falla (AC-2) salvo con --permitir-vacio explícito.
Sale 0 si el conjunto es válido, 1 si no. Comprueba: campos de D1, lista cerrada de
clases, manifiesto (hash, recuentos), split inmutable y correcciones con razón (D3, AC-7),
y confidencialidad (D2, AC-9). Informa de las clases sin control suficiente (AC-11).
"""
import argparse, hashlib, json, re, sys
from pathlib import Path

FIELDS = ("schema_version", "id", "input", "expected", "expected_severity", "reasoning",
          "failure_class", "origin_pr", "date", "reviewer_source", "split")
ID_RE = re.compile(r"^GS-\d{4}$")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
FILE_RE = re.compile(r"^cases-v(\d{4})\.jsonl$")
# AC-9: correos, rutas de máquina y marcas de nivel N3+. Los nombres de persona los revisa la persona.
PRIVATE = [
    ("correo", re.compile(r"[\w.+-]+@[\w-]+\.[\w.-]+")),
    ("ruta de máquina", re.compile(r"(/home/|/Users/|/root/|[A-Za-z]:\\\\?(Users|Documents))")),
    ("nivel N3+", re.compile(r"\bN(3|4|4b)\b")),
]


def scan_private(text, where, errs):
    for name, rx in PRIVATE:
        if rx.search(text):
            errs.append(f"{where}: contiene {name} (AC-9)")


def check_case(c, n, fname, classes, errs):
    w = f"{fname}:{n}"
    if not isinstance(c, dict):
        errs.append(f"{w}: no es un objeto"); return
    for f in FIELDS:
        if f not in c:
            errs.append(f"{w}: falta el campo {f}")
    if errs and any(e.startswith(w + ": falta") for e in errs):
        return
    if c["schema_version"] != 1:
        errs.append(f"{w}: schema_version desconocido")
    if not (isinstance(c["id"], str) and ID_RE.match(c["id"])):
        errs.append(f"{w}: id no es GS-NNNN")
    for f in ("input", "reasoning"):
        if not (isinstance(c[f], str) and c[f].strip()):
            errs.append(f"{w}: {f} vacío")
    if c["split"] not in ("tuning", "control"):
        errs.append(f"{w}: split debe ser tuning o control (AC-7)")
    if c["reviewer_source"] not in ("codex", "claude"):
        errs.append(f"{w}: reviewer_source debe ser codex o claude")
    if not (isinstance(c["origin_pr"], int) and not isinstance(c["origin_pr"], bool) and c["origin_pr"] > 0):
        errs.append(f"{w}: origin_pr debe ser un número de PR")
    if not (isinstance(c["date"], str) and DATE_RE.match(c["date"])):
        errs.append(f"{w}: date no es AAAA-MM-DD")
    for opt in ("synthetic", "missed"):
        if opt in c and not isinstance(c[opt], bool):
            errs.append(f"{w}: {opt} debe ser booleano")
    fc = c["failure_class"]
    if fc is not None and not isinstance(fc, str):
        errs.append(f"{w}: failure_class debe ser texto o null"); return
    if c["expected"] == "HOLD":
        if c["expected_severity"] not in ("P0", "P1"):
            errs.append(f"{w}: HOLD exige expected_severity P0 o P1")
        if c["failure_class"] not in classes:
            errs.append(f"{w}: failure_class fuera de la lista cerrada")
    elif c["expected"] == "PASS":
        if c["expected_severity"] not in ("", None):
            errs.append(f"{w}: PASS exige expected_severity vacío")
        if c["failure_class"] is not None and c["failure_class"] not in classes:
            errs.append(f"{w}: failure_class fuera de la lista cerrada")
    else:
        errs.append(f"{w}: expected debe ser HOLD o PASS")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=str(Path(__file__).resolve().parent.parent / "tests/golden/reviewer-golden"))
    ap.add_argument("--permitir-vacio", action="store_true",
                    help="acepta un conjunto sin casos (AC-2 sigue abierto)")
    args = ap.parse_args()
    d = Path(args.dir)
    errs, notes = [], []
    try:
        classes_raw = (d / "classes.json").read_bytes()
        classes = set(json.loads(classes_raw)["classes"])
        man = json.loads((d / "manifest.json").read_text())
    except (OSError, ValueError, KeyError) as e:
        print(f"ERROR: classes.json o manifest.json ilegible: {e}"); return 1
    scan_private(json.dumps(man, ensure_ascii=False), "manifest.json", errs)
    scan_private(classes_raw.decode("utf-8", "replace"), "classes.json", errs)
    if hashlib.sha256(classes_raw).hexdigest() != man.get("classes_sha256"):
        errs.append("classes.json: hash distinto de manifest.classes_sha256 (la lista de clases va ligada a la versión)")

    listed = {f.get("file"): f.get("sha256") for f in man.get("files", [])}
    on_disk = sorted(p.name for p in d.iterdir() if FILE_RE.match(p.name))
    if sorted(listed) != on_disk:
        errs.append("manifest.files no coincide con los cases-vNNNN.jsonl presentes")
    if on_disk and man.get("set_version") != int(FILE_RE.match(on_disk[-1]).group(1)):
        errs.append("set_version no coincide con la última versión")

    seen = {}      # id -> (split, caso) de la versión anterior que lo definió
    latest = {}
    prev_ids = None
    for name in on_disk:
        raw = (d / name).read_bytes()
        if hashlib.sha256(raw).hexdigest() != listed.get(name):
            errs.append(f"{name}: hash distinto del manifiesto")
        text = raw.decode("utf-8", "replace")
        scan_private(text, name, errs)
        ids_here = set()
        for n, line in enumerate(text.splitlines(), 1):
            if not line.strip():
                continue
            try:
                c = json.loads(line)
            except ValueError:
                errs.append(f"{name}:{n}: JSON ilegible"); continue
            before = len(errs)
            check_case(c, n, name, classes, errs)
            if len(errs) != before or not isinstance(c, dict):
                continue
            if c["id"] in ids_here:
                errs.append(f"{name}:{n}: id duplicado {c['id']}")
            ids_here.add(c["id"])
            if c["id"] in seen:
                prev = seen[c["id"]]
                if prev["split"] != c["split"]:
                    errs.append(f"{name}:{n}: {c['id']} cambia de split {prev['split']}->{c['split']} (AC-7)")
                changed = {k: v for k, v in c.items() if k != "correction_reason"} != \
                          {k: v for k, v in prev.items() if k != "correction_reason"}
                if changed and not str(c.get("correction_reason", "")).strip():
                    errs.append(f"{name}:{n}: {c['id']} corregido sin correction_reason")
            seen[c["id"]] = c
            latest[c["id"]] = c
        if prev_ids is not None:
            for gone in sorted(prev_ids - ids_here):
                errs.append(f"{name}: elimina {gone} de la versión anterior (D2: solo se añade; AC-7)")
        prev_ids = ids_here

    # recuentos del manifiesto contra el estado vigente (última definición de cada id)
    cs = list(latest.values())
    by_class, by_split = {}, {"tuning": 0, "control": 0}
    for c in cs:
        by_split[c["split"]] += 1
        if c["expected"] == "HOLD":
            by_class.setdefault(c["failure_class"], {"tuning": 0, "control": 0})[c["split"]] += 1
    exp = man.get("counts", {})
    if exp.get("total") != len(cs): errs.append("counts.total no coincide")
    if exp.get("by_split") != by_split: errs.append("counts.by_split no coincide")
    if exp.get("by_class") != by_class: errs.append("counts.by_class no coincide")
    if exp.get("negatives") != sum(1 for c in cs if c["expected"] == "PASS"): errs.append("counts.negatives no coincide")

    w = man.get("weights")
    keys = ("fn_p0", "fn_p1", "false_alarm")
    if not (isinstance(w, dict) and all(isinstance(w.get(k), int) and not isinstance(w.get(k), bool) and w[k] >= 0 for k in keys)):
        errs.append("weights: fn_p0, fn_p1 y false_alarm deben ser enteros >= 0")
    elif not (w["fn_p0"] >= w["fn_p1"] >= w["false_alarm"]):
        errs.append("weights: se exige fn_p0 >= fn_p1 >= false_alarm (D5)")

    minc = man.get("min_control_per_class")
    if not isinstance(minc, int) or minc < 1:
        errs.append("min_control_per_class debe ser un entero >= 1")
    else:
        for k in sorted(classes):
            if by_class.get(k, {}).get("control", 0) < minc:
                notes.append(f"{k}: sin control suficiente (< {minc}); no se declara mejora en esta clase (AC-11)")
    if not cs:
        if args.permitir_vacio:
            notes.append("conjunto sin casos: AC-2 pendiente de hallazgos P0/P1 confirmados")
        else:
            errs.append("conjunto sin casos: AC-2 abierto; usa --permitir-vacio solo de forma explícita")

    for e in errs:
        print("ERROR:", e)
    for n in notes:
        print("AVISO:", n)
    if errs:
        return 1
    print(f"OK: versión {man.get('set_version')}, {len(cs)} casos")
    return 0


if __name__ == "__main__":
    sys.exit(main())
