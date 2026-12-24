#!/usr/bin/env python3
"""Cada regla de checks.py con una respuesta que cumple y otra que no (sin modelos)."""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import checks  # noqa: E402

FINDING = 'verdict: "fail"\nfindings:\n  - id: "CFA-001"\n    premise_id: "%s"\n    severity: "critical"\n'
CLEAN = 'verdict: "pass"\nscore: 100\nfindings: []\n'
ABSTAIN = 'verdict: "abstain"\nfindings: []\n'


def main():
    with open(os.path.join(HERE, "corpus.json"), encoding="utf-8") as f:
        cases = json.load(f)["cases"]
    fails, n = [], 0

    def expect(cid, text, want):
        nonlocal n
        n += 1
        got = checks.check(cid, text)
        if got != want:
            fails.append(f"{cid}: {got} != {want} para {text!r}")

    for c in cases:
        cid = c["id"]
        exp = checks.EXPECT[cid]
        if exp is None:  # sin hallazgos: documento limpio o defecto de otro modo
            expect(cid, CLEAN, "pass")
            expect(cid, "```yaml\n" + CLEAN + "```\n", "pass")
            expect(cid, FINDING % "P1", "fail")
            expect(cid, "sin formato", "fail")
            if c["type"] == "golden":
                expect(cid, ABSTAIN, "fail")
        else:
            expect(cid, FINDING % exp, "pass")
            expect(cid, FINDING % "P99", "fail")
            expect(cid, CLEAN, "fail")
            expect(cid, (FINDING % exp).replace('"fail"', '"abstain"'), "fail")
    n += 1
    if set(checks.EXPECT) != {c["id"] for c in cases}:
        fails.append("EXPECT y corpus no tienen los mismos ids")
    n += 1
    try:
        checks.check("ZZ", CLEAN)
        fails.append("id desconocido no falla cerrado")
    except KeyError:
        pass
    print(f"{n} comprobaciones, {len(fails)} fallos")
    for f in fails:
        print(f)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
