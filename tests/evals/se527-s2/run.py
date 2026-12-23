#!/usr/bin/env python3
"""SE-527 S2 — validación D3: cuatro sub-jueces (A) frente a coherence-stage-judge (B).

Reutiliza el arnés de SE-511 (tests/evals/se511-d4/run.py) sin tocarlo: mismas llamadas,
mismo bootstrap y misma regla `verdict`. Único cambio: en A el prompt de sistema es el
sub-juez del modo de cada caso; en B, siempre el agente fusionado.

  build    congela variants/A-<modo>.md (--base-ref) y variants/B.md (árbol de trabajo)
  run      llamadas (A y B, sonnet y haiku, 3 repeticiones)
  analyze  diferencias pareadas B − A, IC 95 % y veredicto

Prerregistro: docs/evidence/SE-527-S2-prerregistro.md (commiteado antes de la 1.ª llamada).
"""
import argparse
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
VARIANTS = os.path.join(HERE, "variants")
MODES = ("factual", "scope", "objectives", "premise-drift")
MARKER = "variante A: el prompt es A-<modo>.md del modo de cada caso\n"


def prompt_for(sp_text, msg, cases, a_texts):
    """Prompt de sistema efectivo. Un mensaje fuera del corpus falla cerrado (KeyError)."""
    if sp_text != MARKER:
        return sp_text
    return a_texts[{c["msg"]: c["mode"] for c in cases}[msg]]


def read(ref, path):
    if ref is None:
        with open(os.path.join(ROOT, path), encoding="utf-8") as f:
            return f.read()
    return subprocess.run(["git", "-C", ROOT, "show", f"{ref}:{path}"], capture_output=True,
                          text=True, check=True).stdout


def text_of(name):
    with open(os.path.join(VARIANTS, name), encoding="utf-8") as f:
        return f.read()


def build(base_ref):
    os.makedirs(VARIANTS, exist_ok=True)
    sources = {f"A-{m}.md": (base_ref, f".opencode/agents/coherence-{m}-judge.md") for m in MODES}
    sources["B.md"] = (None, ".opencode/agents/coherence-stage-judge.md")
    texts = {n: read(ref, p) for n, (ref, p) in sources.items()}
    texts["A.md"] = MARKER
    sources["A.md"] = ("-", "-")
    meta = {}
    for name, txt in sorted(texts.items()):
        with open(os.path.join(VARIANTS, name), "w", encoding="utf-8") as f:
            f.write(txt)
        ref, path = sources[name]
        meta[name] = {"ref": ref or "worktree", "file": path, "bytes": len(txt.encode()),
                      "sha256": hashlib.sha256(txt.encode()).hexdigest()}
    with open(os.path.join(VARIANTS, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=1)
    print(json.dumps(meta, indent=1))


def verify_frozen():
    for name, m in json.loads(text_of("meta.json")).items():
        if hashlib.sha256(text_of(name).encode()).hexdigest() != m["sha256"]:
            raise SystemExit(f"variante {name} distinta de la congelada")


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def harness():
    sys.path.insert(0, os.path.join(ROOT, "tests", "evals", "se511-d4"))
    h = load("se511_run", os.path.join(ROOT, "tests", "evals", "se511-d4", "run.py"))
    h.HERE = HERE
    h.checks = load("se527_s2_checks", os.path.join(HERE, "checks.py"))
    return h


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd", choices=["build", "run", "analyze"])
    ap.add_argument("--base-ref", default="origin/main")
    ap.add_argument("--models", default="sonnet,haiku")
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--max-calls", type=int, default=400)
    a = ap.parse_args()
    if a.cmd == "build":
        build(a.base_ref)
        return
    verify_frozen()
    h = harness()
    raw = os.path.join(HERE, "results", "raw.jsonl")
    os.makedirs(os.path.dirname(raw), exist_ok=True)
    if a.cmd == "analyze":
        h.analyze(raw, os.path.join(HERE, "results", "summary.json"), "B")
        return
    tmp = os.path.expanduser("~/.cache/quema-tmp")
    os.makedirs(tmp, exist_ok=True)
    tempfile.tempdir = tmp
    with open(os.path.join(HERE, "corpus.json"), encoding="utf-8") as f:
        cases = json.load(f)["cases"]
    a_texts = {m: text_of(f"A-{m}.md") for m in MODES}
    call = h.call
    h.call = lambda model, sp, msg: call(model, prompt_for(sp, msg, cases, a_texts), msg)
    h.run(a.models.split(","), a.reps, a.workers, raw, a.max_calls, "B", None)


if __name__ == "__main__":
    main()
