#!/usr/bin/env python3
"""Genera un escenario de comparación para tests/bats/test-ci-bats-sombra.bats (sin red).

Uso: python3 -I bats-sombra-gen.py <dir_salida> <raiz_repo> [variante ...]

Escenario base, en modo dinámico, con selección «test-a test-b test-c» repartida en 4 grupos: b0=a, b1=b, b2=c y
b3 vacío (el plan acredita 0). Los dos flujos terminan en verde y ejecutan las mismas pruebas. Las etapas de cada
job salen de los workflows reales mediante el propio comparador, para que el fixture no se desfase de ellos.

Los grupos salen de la matriz de bats-sombra.yml (fijos-a, fijos-b, post, b0..b3). Variantes: sin-<job>, <job>-omitido, <job>-cancelado, <job>-timeout, <job>-fallo, <job>-log-ausente,
<grupo>-sin-resultados, actual-en-curso, actual-sin-resultados, actual-fallo, actual-ausente, b3-vacio-sin-plan,
b1-vacio-con-suites, prueba-extra, etapa-ausente-fijos, sin-autotest, ci-corta-en-b (la CI para en la primera
suite roja, b1-fallo en ambos), cruzado y cruzado-distinto (los runs no comparten head_sha; los logs dicen qué SHA
probó cada uno).

El job «Piloto sombra / autotest» (130 s) está siempre en el run de la sombra y no es uno de los ocho comparados.
"""
import importlib.util
import json
import sys
from pathlib import Path

out, raiz, variantes = Path(sys.argv[1]), Path(sys.argv[2]), set(sys.argv[3:])
spec = importlib.util.spec_from_file_location("cmp", raiz / "scripts/ci-bats-sombra-compare.py")
cmp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cmp)
ci_wf = (raiz / ".github/workflows/ci.yml").read_text()
sb_wf = (raiz / ".github/workflows/bats-sombra.yml").read_text()
out.mkdir(parents=True, exist_ok=True)
SHA = "abc1234def"

SUITES = {
    "tests/bats/test-a.bats": ["1..2", "ok 1 a uno", "ok 2 a dos"],
    "tests/bats/test-b.bats": ["1..1", "ok 1 b uno"],
    "tests/bats/test-c.bats": ["1..1", "ok 1 c uno"],
}
FIJOS = {"fijos-a": ["1..1", "ok 1 fijo uno", "test_x (tests.python.test_x.T.test_x) ... ok"],
         "fijos-b": ["1..1", "ok 1 fijo dos"]}
FIJOS_TODOS = FIJOS["fijos-a"] + FIJOS["fijos-b"]
PLAN = {"b0": ["tests/bats/test-a.bats"], "b1": ["tests/bats/test-b.bats"], "b2": ["tests/bats/test-c.bats"], "b3": []}


def pasos(todos, esperados, fallo_en=None):
    r, caido = [], False
    for n in todos:
        if n not in esperados or caido:
            r.append({"name": n, "conclusion": "skipped"})
        elif n == fallo_en:
            r.append({"name": n, "conclusion": "failure"})
            caido = True
        else:
            r.append({"name": n, "conclusion": "success"})
    return r


def job(i, nombre, ini, fin, todos, esperados, concl="success", status="completed", fallo_en=None):
    hecho = status == "completed"
    return {"id": i, "name": nombre, "status": status, "conclusion": concl if hecho else None,
            "started_at": f"2026-12-03T07:{ini}Z", "completed_at": f"2026-12-03T07:{fin}Z" if hecho else None,
            "steps": pasos(todos, esperados, fallo_en)}


def log(i, lineas):
    (out / f"log-{i}.txt").write_text("".join(f"2026-12-03T07:01:00.0000000Z {l}\n" for l in lineas))


# ── Run actual ──
ci_todos = [n for n, _ in cmp.pasos_job(ci_wf, "bats-tests")]
ci_esp, _ = cmp.esperados_ci(ci_wf, "dinamico")
ci_lineas = FIJOS_TODOS + [l for s in SUITES.values() for l in s]
if "actual-fallo" in variantes:
    ci_job = job(10, "BATS Hook Tests", "00:00", "20:00", ci_todos, ci_esp, "failure",
                 fallo_en="Run selected BATS tests (dynamic)")
    ci_lineas = [l.replace("ok 1 b uno", "not ok 1 b uno") for l in ci_lineas]
elif "ci-corta-en-b" in variantes:
    ci_job = job(10, "BATS Hook Tests", "00:00", "20:00", ci_todos, ci_esp, "failure",
                 fallo_en="Run selected BATS tests (dynamic)")
    ci_lineas = FIJOS_TODOS + SUITES["tests/bats/test-a.bats"] + ["1..1", "not ok 1 b uno", "FAIL: test-b.bats"]
elif "actual-en-curso" in variantes:
    ci_job = job(10, "BATS Hook Tests", "00:00", "20:00", ci_todos, ci_esp, status="in_progress")
else:
    ci_job = job(10, "BATS Hook Tests", "00:00", "20:00", ci_todos, ci_esp)
if "actual-sin-resultados" in variantes:
    ci_lineas = ["Run bats", "todo bien, sin TAP"]
ci_jobs = [] if "actual-ausente" in variantes else [ci_job]
(out / "jobs-1.json").write_text(json.dumps({"jobs": ci_jobs + [
    {"id": 11, "name": "Validate workspace", "status": "completed", "conclusion": "success",
     "started_at": "2026-12-03T07:00:00Z", "completed_at": "2026-12-03T07:05:00Z", "steps": []}]}))
CRUZADOS = {"cruzado", "cruzado-distinto", "cruzado-otro-sha"}
# El mensaje del merge de checkout nombra el commit de la rama probada; «otro-sha» nombra uno ajeno al pedido.
PROBADO = "fff0000aaa" if "cruzado-otro-sha" in variantes else SHA
if variantes & CRUZADOS:
    ci_lineas = [f"HEAD is now at 1111111aaaa Merge {PROBADO} into main"] + ci_lineas
log(10, ci_lineas)

# ── Run sombra ──
plan = {k: list(v) for k, v in PLAN.items()}
plan_lineas = ["SOMBRA-MODO dinamico"]
for b, ss in plan.items():
    plan_lineas += [f"SOMBRA-PLAN {b} {s}" for s in ss]
    if not ("b3-vacio-sin-plan" in variantes and b == "b3"):
        plan_lineas.append(f"SOMBRA-PLAN-TOTAL {b} {len(ss)}")
if "b1-vacio-con-suites" in variantes:
    plan["b1"] = []  # el grupo no ejecuta nada aunque el plan le asignó test-b

sb_jobs = []
IDS = {"selección": 20, "fijos": 21, "fijos-a": 21, "fijos-b": 29, "post": 22, "b0": 23, "b1": 24, "b2": 25, "b3": 26,
       "veredicto": 27}
ids = {g: IDS[g] for g in ["selección"] + cmp.grupos_matriz(sb_wf) + ["veredicto"]}
for g, i in ids.items():
    if f"sin-{g}" in variantes:
        continue
    clave = {"selección": "plan", "veredicto": "veredicto"}.get(g, "grupo")
    todos = [n for n, _ in cmp.pasos_job(sb_wf, clave)]
    esp, _ = cmp.esperados_sombra(sb_wf, g)
    if g == "fijos-b" and "etapa-ausente-fijos" in variantes:
        todos = [n for n in todos if n != "Dome guard parity (SE-436 S5)"]
    ini, fin = {"selección": ("00:00", "00:30"), "veredicto": ("08:30", "08:40")}.get(g, ("01:00", "07:00"))
    concl, fallo_en = "success", None
    if f"{g}-omitido" in variantes:
        concl = "skipped"
    if f"{g}-cancelado" in variantes:
        concl = "cancelled"
    if f"{g}-timeout" in variantes:
        concl, fallo_en = "timed_out", "Run BATS group (selección repartida)"
    if f"{g}-fallo" in variantes:
        concl, fallo_en = "failure", "Run BATS group (selección repartida)"
    sb_jobs.append(job(i, cmp.SOMBRA_PREFIX + g, ini, fin, todos, esp, concl, "completed", fallo_en))
    if f"{g}-log-ausente" in variantes:
        continue
    if g == "selección":
        cab = []
        if variantes & {"cruzado", "cruzado-otro-sha"}:
            cab = [f"HEAD is now at 1111111aaaa Merge {PROBADO} into main"]
        if "cruzado-distinto" in variantes:
            cab = ["HEAD is now at 2222222bbbb Otro merge"]
        log(i, cab + plan_lineas)
    elif g in FIJOS:
        log(i, FIJOS[g])
    elif g in plan:
        lineas = ["SOMBRA-MODO dinamico"]
        for s in plan[g]:
            res = SUITES[s]
            if f"{g}-sin-resultados" in variantes:
                res = ["bats salió sin TAP"]
            if f"{g}-fallo" in variantes:
                res = [l.replace("ok 1 b uno", "not ok 1 b uno") for l in res]
            lineas += [f"SOMBRA-SUITE {s}"] + res
        if "prueba-extra" in variantes and g == "b2":
            lineas += ["SOMBRA-SUITE tests/bats/test-extra.bats", "1..1", "ok 1 prueba extra"]
        log(i, lineas)
    else:
        log(i, ["sin pruebas"])
if "sin-autotest" not in variantes:
    sb_jobs.append({"id": 28, "name": "Piloto sombra / autotest", "status": "completed", "conclusion": "success",
                    "started_at": "2026-12-03T07:01:00Z", "completed_at": "2026-12-03T07:03:10Z",
                    "html_url": "https://example.invalid/job/28", "steps": []})
(out / "jobs-2.json").write_text(json.dumps({"jobs": sb_jobs}))

(out / "runs.json").write_text(json.dumps({"workflow_runs": [
    {"id": 1, "name": "CI", "event": "pull_request", "head_sha": SHA, "html_url": "https://example.invalid/run/1"},
    {"id": 2, "name": "BATS sombra (piloto)", "event": "pull_request",
     "head_sha": "9999999eee" if variantes & CRUZADOS else SHA,
     "html_url": "https://example.invalid/run/2"},
    {"id": 9, "name": "BATS sombra (piloto)", "event": "workflow_dispatch", "head_sha": SHA,
     "html_url": "https://example.invalid/run/9"},
    {"id": 3, "name": "CI", "event": "pull_request", "head_sha": "fff0000aaa", "html_url": "https://example.invalid/run/3"},
]}))
