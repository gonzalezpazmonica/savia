#!/usr/bin/env python3
"""run.py: la variante A usa el agente del modo de cada caso y B el fusionado (sin modelos)."""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run  # noqa: E402


def main():
    with open(os.path.join(HERE, "corpus.json"), encoding="utf-8") as f:
        cases = json.load(f)["cases"]
    a_texts = {m: f"agente-{m}" for m in run.MODES}
    fails = []
    for c in cases:
        if f"mode: {c['mode']}\n" not in c["msg"]:
            fails.append(f"{c['id']}: el mensaje no declara su modo")
        if run.prompt_for(run.MARKER, c["msg"], cases, a_texts) != f"agente-{c['mode']}":
            fails.append(f"{c['id']}: A no usa el agente del modo {c['mode']}")
        if run.prompt_for("agente-fusionado", c["msg"], cases, a_texts) != "agente-fusionado":
            fails.append(f"{c['id']}: B cambiada")
    try:
        run.prompt_for(run.MARKER, "mensaje ajeno", cases, a_texts)
        fails.append("mensaje fuera del corpus no falla cerrado")
    except KeyError:
        pass
    for m in run.MODES:
        kinds = [c["type"] for c in cases if c["mode"] == m]
        if len(kinds) < 4 or "golden" not in kinds or "trap" not in kinds:
            fails.append(f"modo {m}: faltan tareas ({kinds})")
    print(f"{len(cases)} casos, {len(fails)} fallos")
    for f in fails:
        print(f)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
