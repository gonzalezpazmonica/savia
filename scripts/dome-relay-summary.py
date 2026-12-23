#!/usr/bin/env python3
"""Resumen del modo «observar» de la regla de retransmisión (SE-462).

Lee el registro local que escriben el guard de cúpulas y su gemelo de savia-gates, y dice cuántas veces habría
bloqueado, por clase de destino y en cuántas sesiones. Sin registro no hay dato: dice «sin datos», nunca cero.

Uso: dome-relay-summary.py [--log FICHERO]
"""
from __future__ import annotations

import argparse
import json
import os
import sys

CLASSES = ("subida", "PR", "web", "correo", "cupula")
FIELDS = {"fecha": str, "destino": str, "nivel": str, "autonoma": bool, "sesion": str}


def read(path: str) -> tuple[list[dict], int]:
    records, bad = [], 0
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                r = json.loads(line)
            except (ValueError, RecursionError):
                r = None
            if (isinstance(r, dict) and all(isinstance(r.get(k), t) for k, t in FIELDS.items())
                    and r["destino"] in CLASSES):
                records.append(r)
            else:
                bad += 1
    return records, bad


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--log", default=os.path.join(os.path.expanduser("~"), ".savia", "dome-relay-observado.jsonl"))
    path = ap.parse_args(argv).log
    try:
        records, bad = read(path)
    except FileNotFoundError:
        records, bad = [], 0
    except OSError as exc:
        print(f"sin datos: no se puede leer {path} ({exc.strerror})")
        return 1
    if not records:
        print(f"sin datos: no hay ningún caso registrado en {path}")
        print("no es un cero: la regla puede no estar activa, no haber habido casos o no haber podido anotar")
        if bad:
            print(f"líneas ilegibles: {bad}")
        return 0
    dates = sorted(r["fecha"] for r in records)
    print(f"habría bloqueado: {len(records)}")
    for c in CLASSES:
        print(f"  {c}: {sum(r['destino'] == c for r in records)}")
    print(f"sesiones distintas: {len({r['sesion'] for r in records if r['sesion'] != 'sin-id'})}")
    print(f"casos sin identificador de sesión: {sum(r['sesion'] == 'sin-id' for r in records)}")
    print(f"en sesión autónoma: {sum(r['autonoma'] for r in records)}")
    print(f"periodo: {dates[0]} a {dates[-1]}")
    if bad:
        print(f"líneas ilegibles: {bad}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
