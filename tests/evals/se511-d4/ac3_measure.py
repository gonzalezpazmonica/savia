#!/usr/bin/env python3
"""SE-511 AC-3 — tokens del proveedor del contexto fijo por turno, por frontend.

Método (el de D4d, prerregistrado allí): run.py::call con Haiku, mensaje «Hola.», N llamadas por
system prompt, mediana de tokens_in (input + cache_creation + cache_read). Tokens del bloque =
mediana(bloque) − mediana(vacío «.»). Se compara con caracteres / 4 (método por defecto de D2).

Textos medidos (todos del árbol de trabajo, sin ficheros gitignored ni perfil):
  cc_versioned   lo que cuenta `context-fixed-measure.sh --versioned` (CLAUDE.md + @imports)
  cc_hooks       additionalContext de los hooks de SessionStart/UserPromptSubmit con la fixture
                 de D2, HOME vacío y worktree desechable de HEAD (mismo entorno que --hooks)
  cc_total       cc_versioned + cc_hooks (la cifra que juzga AC-3)
  oc_script      lo que cuenta `--versioned --entry opencode` (.opencode/CLAUDE.md + CLAUDE.md)
  oc_config      los ficheros versionados de `instructions` en opencode.json, que es lo que
                 OpenCode carga como instrucciones (sin el perfil activo, gitignored)

Uso: python3 tests/evals/se511-d4/ac3_measure.py --reps 5 --out results/tokcount-AC3-<fecha>.json
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, HERE)
import run  # noqa: E402


def measurer(*args):
    p = subprocess.run(["bash", os.path.join(ROOT, "scripts/context-fixed-measure.sh"), *args, "--json"],
                       capture_output=True, text=True, check=True)
    return json.loads(p.stdout)


def files_text(rels):
    return "\n".join(open(os.path.join(ROOT, r), encoding="utf-8").read() for r in rels)


def hooks_text():
    """Mismo entorno que run_hooks_once de context-fixed-measure.sh, pero devuelve el texto."""
    s = json.load(open(os.path.join(ROOT, ".claude/settings.json"), encoding="utf-8"))
    cmds = [h["command"] for ev in ("SessionStart", "UserPromptSubmit") for g in s["hooks"][ev]
            for h in g["hooks"] if h.get("type", "command") == "command"]
    fix = open(os.path.join(ROOT, "tests/fixtures/context-fixed/turn.json"), "rb").read()
    tmp = tempfile.mkdtemp(prefix="ac3-")
    wt = os.path.join(tmp, "wt")
    subprocess.run(["git", "-C", ROOT, "worktree", "add", "-q", "--detach", wt, "HEAD"], check=True)
    out = []
    try:
        for c in cmds:
            with tempfile.TemporaryDirectory() as home:
                env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": home, "TZ": "UTC",
                       "LC_ALL": "C.UTF-8", "CLAUDE_PROJECT_DIR": wt, "no_proxy": "*"}
                p = subprocess.run(["bash", "-c", c], input=fix, capture_output=True, env=env, cwd=wt, timeout=30)
            t = p.stdout.decode("utf-8", "replace")
            try:
                j = json.loads(t)
                t = j.get("hookSpecificOutput", {}).get("additionalContext", "") if isinstance(j, dict) else t
            except ValueError:
                pass
            if t:
                out.append(t)
    finally:
        subprocess.run(["git", "-C", ROOT, "worktree", "remove", "--force", wt], capture_output=True)
        shutil.rmtree(tmp, ignore_errors=True)
    return "".join(out)


def median(xs):
    xs = sorted(xs)
    n = len(xs)
    return xs[n // 2] if n % 2 else (xs[n // 2 - 1] + xs[n // 2]) / 2


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--reps", type=int, default=5)
    ap.add_argument("--model", default="haiku")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    v = measurer("--versioned")
    vo = measurer("--versioned", "--entry", "opencode")
    h = measurer("--hooks")
    cfg = json.load(open(os.path.join(ROOT, "opencode.json"), encoding="utf-8"))["instructions"]
    oc_files = [r for r in cfg if not run_is_ignored(r)]
    texts = {
        "vacio": ".",
        "cc_versioned": files_text([p["name"] for p in v["pieces"]]),
        "cc_hooks": hooks_text(),
        "oc_script": files_text([p["name"] for p in vo["pieces"]]),
        "oc_config": files_text(oc_files),
    }
    texts["cc_total"] = texts["cc_versioned"] + "\n" + texts["cc_hooks"]
    if len(texts["cc_hooks"]) != h["chars"]:
        raise SystemExit(f"hooks: {len(texts['cc_hooks'])} caracteres aquí frente a {h['chars']} del medidor")
    res = {"metodo": "run.py::call %s, mensaje 'Hola.', %d llamadas por texto; mediana de tokens_in; "
                     "bloque = mediana − mediana(vacío)" % (a.model, a.reps),
           "orden": "python3 tests/evals/se511-d4/ac3_measure.py --reps %d --model %s --out %s" % (a.reps, a.model, a.out),
           "head": subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True,
                                  text=True).stdout.strip(),
           "medidor": {"versioned": v["tokens"], "versioned_opencode": vo["tokens"], "hooks": h["tokens"]},
           "oc_config_files": oc_files, "textos": {}}
    for k, t in texts.items():
        calls = [run.call(a.model, t, "Hola.") for _ in range(a.reps)]
        bad = [c for c in calls if c.get("status") != "ok"]
        if bad:
            raise SystemExit(f"{k}: llamada fallida {bad[0]}")
        res["textos"][k] = {"chars": len(t), "bytes": len(t.encode()), "chars_div4": len(t) // 4,
                            "tokens_in": [c["tokens_in"] for c in calls],
                            "model_resolved": sorted({c["model_resolved"] for c in calls})}
    base = median(res["textos"]["vacio"]["tokens_in"])
    for k, r in res["textos"].items():
        r["proveedor"] = median(r["tokens_in"]) - base
        r["chars_por_token"] = round(r["chars"] / r["proveedor"], 2) if r["proveedor"] > 0 else None
        r["mayor_de_dos"] = max(r["proveedor"], r["chars_div4"])
    json.dump(res, open(os.path.join(HERE, a.out), "w"), indent=1, ensure_ascii=False)
    print(json.dumps({k: {x: r[x] for x in ("chars", "chars_div4", "proveedor", "mayor_de_dos")}
                      for k, r in res["textos"].items()}, indent=1))


def run_is_ignored(rel):
    return subprocess.run(["git", "-C", ROOT, "check-ignore", "-q", "--", rel]).returncode == 0


if __name__ == "__main__":
    main()
