#!/usr/bin/env python3
"""merge-queue-measure.py — SE-556 S0: cola de fusiones medida (solo lectura).

  fetch  --repo OWNER/NAME --since YYYY-MM-DD --out FILE   consultas GraphQL de lectura a GitHub -> JSON de entrada
  report --github FILE --cutoff-date YYYY-MM-DD --as-of ISO [--registry-dir DIR] [--format json|md]

Entrada de `report` ({"prs": [...]}), una PR por elemento:
  number, ready_at (o null), merged_at (o null), closed_at, main_updates (int o null),
  runs: [{check, sha, ts}]
Registro local (opcional, N3, solo lectura): directorio de ficheros *.jsonl del mismo repositorio.
  - ledger.jsonl del merge-sprint (SE-433): {"event": "MERGED"|"RESYNC", "pr": "N", "ts": ISO, ...};
    da las puestas al dia del sprint (RESYNC) de cada PR que el sprint fusiono. Eventos tras --as-of ignorados.
  - {"pr": N, "ready_at": ISO}: solo rellena ready_at ausente.
Ausente, vacio o ilegible -> "sin datos" (nunca cero); con alguna linea ilegible el recuento de RESYNC
tampoco se da, porque la linea perdida podia ser uno.

Metricas por PR fusionada: espera (lista -> fusionada, horas), repeticiones de CI (por commit nuevo /
relanzamiento sin commit), puestas al dia con main. Ventanas antes/despues de --cutoff-date por fecha de fusion.
Mediana y p90 por rango mas cercano; n siempre visible. Sin reloj: --as-of fija el corte, salida determinista.
El informe solo contiene agregados: ni numeros de PR, ni personas, ni rutas. No escribe en GitHub ni en el registro.
Python stdlib.
"""
import argparse
import datetime as dt
import json
import math
import os
import subprocess
import sys

MIN_N = 10
CONCURRENT = ["volumen de PR", "tamaño de las PR", "entrada de la delegación de fusiones rutinarias"]


def ts(v):
    if not v:
        return None
    try:
        return dt.datetime.fromisoformat(v.replace("Z", "+00:00")).astimezone(dt.timezone.utc)
    except (ValueError, AttributeError):
        return None


def rank(vals, p):
    s = sorted(vals)
    return float(s[max(1, math.ceil(p * len(s))) - 1]) if s else None


def stat(vals, excluded):
    return {"n": len(vals), "included": len(vals), "excluded": dict(sorted(excluded.items())),
            "median": rank(vals, 0.5), "p90": rank(vals, 0.9)}


def read_registry(path, lim):
    """Devuelve ({pr: ready_at}, estado, {pr fusionada por el sprint: n RESYNC}). Nunca lanza."""
    ready, merged, resyncs, bad = {}, set(), {}, 0
    try:
        names = sorted(n for n in os.listdir(path) if n.endswith(".jsonl")) if path else []
    except OSError:
        names = []
    for n in names:
        try:
            with open(os.path.join(path, n), encoding="utf-8") as f:
                lines = f.read().splitlines()
        except (OSError, UnicodeDecodeError):
            bad += 1
            continue
        for ln in lines:
            if not ln.strip():
                continue
            try:
                o = json.loads(ln)
                if o.get("event") in ("MERGED", "RESYNC"):
                    pr, when = int(o["pr"]), ts(o["ts"])
                    if when is None:
                        bad += 1
                    elif when > lim:
                        continue
                    elif o["event"] == "MERGED":
                        merged.add(pr)
                    else:
                        resyncs[pr] = resyncs.get(pr, 0) + 1
                elif isinstance(o.get("pr"), int) and ts(o.get("ready_at")):
                    ready.setdefault(o["pr"], o["ready_at"])
            except (ValueError, AttributeError, KeyError, TypeError):
                bad += 1
    known = len(merged | set(ready))
    if not known:
        return {}, {"status": "sin datos", "records": None, "unreadable": None}, {}
    sprint = {pr: resyncs.get(pr, 0) for pr in merged}
    return ready, {"status": "ok", "records": known, "unreadable": bad}, sprint


def ci_repeats(runs):
    by_check = {}
    for r in runs:
        by_check.setdefault(r.get("check"), []).append(r.get("sha"))
    if not by_check:
        return None
    # Unidad: la comprobacion. Ambas magnitudes son el maximo entre comprobaciones: relanzar un workflow
    # con 5 checks cuenta 1, igual que un commit nuevo cuenta 1.
    commit = max(len(set(v)) - 1 for v in by_check.values())
    relaunch = max(len(v) - len(set(v)) for v in by_check.values())
    return commit, relaunch


def build(prs, cutoff, as_of, registry):
    reg, reg_state, sprint = (*registry, {})[:3]
    cut = ts(cutoff + "T00:00:00Z")
    lim = ts(as_of)
    win = {k: {"wait": [], "wx": {}, "cm": [], "rl": [], "cx": {}, "up": [], "ux": {}, "rs": [], "rx": {},
               "closed": 0}
           for k in ("before", "after")}
    after_as_of = 0
    for p in prs:
        merged, closed = ts(p.get("merged_at")), ts(p.get("closed_at"))
        end = merged or closed
        if end is None or end > lim:
            after_as_of += 1
            continue
        w = win["before" if end < cut else "after"]
        if merged is None:
            w["closed"] += 1
            continue
        ready = ts(p.get("ready_at")) or ts(reg.get(p.get("number")))
        if ready is None:
            w["wx"]["sin_hora_lista"] = w["wx"].get("sin_hora_lista", 0) + 1
        elif merged < ready:
            w["wx"]["hora_incoherente"] = w["wx"].get("hora_incoherente", 0) + 1
        else:
            w["wait"].append((merged - ready).total_seconds() / 3600)
        c = ci_repeats(p.get("runs") or [])
        if p.get("truncated"):
            w["cx"]["truncada"] = w["cx"].get("truncada", 0) + 1
        elif c is None:
            w["cx"]["sin_ejecuciones_ci"] = w["cx"].get("sin_ejecuciones_ci", 0) + 1
        else:
            w["cm"].append(c[0])
            w["rl"].append(c[1])
        if p.get("truncated"):
            w["ux"]["truncada"] = w["ux"].get("truncada", 0) + 1
        elif isinstance(p.get("main_updates"), int):
            w["up"].append(p["main_updates"])
        else:
            w["ux"]["sin_dato"] = w["ux"].get("sin_dato", 0) + 1
        why = ("sin_registro" if not sprint else "registro_incompleto" if reg_state.get("unreadable")
               else None if p.get("number") in sprint else "fuera_del_registro")
        if why:
            w["rx"][why] = w["rx"].get(why, 0) + 1
        else:
            w["rs"].append(sprint[p["number"]])
    out = {"as_of": as_of, "cutoff_date": cutoff, "excluded_after_as_of": after_as_of,
           "registry": reg_state, "windows": {}, "comparison": {}}
    for k, w in win.items():
        out["windows"][k] = {"closed_unmerged": w["closed"],
                             "wait_hours": stat(w["wait"], w["wx"]),
                             "ci_repeats": {"by_commit": stat(w["cm"], w["cx"]),
                                            "relaunch": stat(w["rl"], w["cx"])},
                             "main_updates": stat(w["up"], w["ux"]),
                             "sprint_resyncs": stat(w["rs"], w["rx"])}
    for name, get in (("wait_hours", lambda x: x["wait_hours"]),
                      ("ci_by_commit", lambda x: x["ci_repeats"]["by_commit"]),
                      ("ci_relaunch", lambda x: x["ci_repeats"]["relaunch"]),
                      ("main_updates", lambda x: x["main_updates"]),
                      ("sprint_resyncs", lambda x: x["sprint_resyncs"])):
        b, a = get(out["windows"]["before"]), get(out["windows"]["after"])
        ok = b["n"] >= MIN_N and a["n"] >= MIN_N
        out["comparison"][name] = {
            "n_before": b["n"], "n_after": a["n"],
            "verdict": "comparable" if ok else "inconcluyente",
            "median_diff": (a["median"] - b["median"]) if ok else None,
            "p90_diff": (a["p90"] - b["p90"]) if ok else None}
    out["notes"] = {"association_only": True, "concurrent_changes": CONCURRENT}
    return out


def nd(v):
    return "sin datos" if v is None else v


def fmt_md(d):
    L = ["# Cola de fusiones medida (SE-556 S0)", "",
         f"Corte: {d['as_of']} · cadencia desde {d['cutoff_date']} · PR fuera del corte: {d['excluded_after_as_of']}",
         f"Registro local: {d['registry']['status']}", "",
         "| Métrica | Ventana | n | Mediana | p90 | Excluidas |", "|---|---|---|---|---|---|"]
    for k in ("before", "after"):
        w = d["windows"][k]
        for label, s in (("espera (h)", w["wait_hours"]), ("CI por commit", w["ci_repeats"]["by_commit"]),
                         ("CI relanzamiento", w["ci_repeats"]["relaunch"]), ("puestas al día", w["main_updates"]),
                         ("puestas al día del sprint", w["sprint_resyncs"])):
            ex = ", ".join(f"{a}: {b}" for a, b in s["excluded"].items()) or "ninguna"
            L.append(f"| {label} | {k} | {s['n']} | {nd(s['median'])} | {nd(s['p90'])} | {ex} |")
        L.append(f"| cerradas sin fusionar | {k} | {w['closed_unmerged']} | | | |")
    L += ["", "## Comparación (después − antes)", ""]
    for k, c in d["comparison"].items():
        L.append(f"- {k}: {c['verdict']} (n antes {c['n_before']}, n después {c['n_after']}); "
                 f"dif. mediana {nd(c['median_diff'])}, dif. p90 {nd(c['p90_diff'])}")
    L += ["", "## Definiciones", "",
          "- Repeticiones de CI: por comprobación; «por commit» = commits nuevos con ejecución, «relanzamiento» = "
          "ejecuciones repetidas sobre el mismo commit; ambas son el máximo entre comprobaciones.",
          "- Puesta al día con main: merge de main en la rama (commit de merge). Las reescrituras de la rama no se cuentan.",
          "- Puestas al día del sprint: eventos RESYNC del registro local por PR fusionada por el merge-sprint; "
          "cota inferior (no ve las hechas fuera del sprint) y no se suma a la serie de GitHub.",
          "- Truncada: PR con más commits, suites, ejecuciones o eventos de los que la consulta devuelve; "
          "se excluye de CI y puestas al día.",
          "", "## Lectura", "",
          "Toda diferencia entre ventanas es una asociación, no causa. Cambiaron a la vez: "
          + ", ".join(d["notes"]["concurrent_changes"]) + "."]
    return "\n".join(L) + "\n"


def cmd_report(a):
    try:
        with open(a.github, encoding="utf-8") as f:
            prs = json.load(f)["prs"]
    except (OSError, ValueError, KeyError, TypeError) as e:
        print(f"error: entrada GitHub ilegible: {type(e).__name__}", file=sys.stderr)
        return 2
    if ts(a.as_of) is None or ts(a.cutoff_date + "T00:00:00Z") is None:
        print("error: --as-of o --cutoff-date no válidos", file=sys.stderr)
        return 2
    d = build(prs, a.cutoff_date, a.as_of, read_registry(a.registry_dir, ts(a.as_of)))
    sys.stdout.write(fmt_md(d) if a.format == "md" else json.dumps(d, indent=2, sort_keys=True) + "\n")
    return 0


LIST_QUERY = """query($q:String!,$c:String){search(query:$q,type:ISSUE,first:2,after:$c){
pageInfo{hasNextPage endCursor} nodes{... on PullRequest{number mergedAt closedAt createdAt isDraft}}}}"""

# Una consulta por PR, commits de 5 en 5: con 10 PR x 50 commits la busqueda daba HTTP 502 (coste GraphQL).
# checkType:ALL pide todas las ejecuciones, no solo las ultimas (si no, los relanzamientos serian siempre 0).
PR_QUERY = """query($o:String!,$r:String!,$n:Int!,$cc:String){repository(owner:$o,name:$r){pullRequest(number:$n){
timelineItems(first:100,itemTypes:[READY_FOR_REVIEW_EVENT]){pageInfo{hasNextPage} nodes{__typename ... on ReadyForReviewEvent{createdAt}}}
commits(first:5,after:$cc){pageInfo{hasNextPage endCursor} nodes{commit{oid message
checkSuites(first:20){pageInfo{hasNextPage} nodes{checkRuns(first:40,filterBy:{checkType:ALL}){pageInfo{hasNextPage} nodes{name completedAt}}}}}}}}}}"""


def run_gh(query, variables):
    """Una consulta GraphQL de lectura; devuelve el JSON o None si falla."""
    cmd = ["gh", "api", "graphql", "-f", f"query={query}"]
    for k, v in variables.items():
        if v is not None:
            cmd += ["-F" if isinstance(v, int) else "-f", f"{k}={v}"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        return None
    try:
        return json.loads(r.stdout)
    except ValueError:
        return None


def fetch_pr(owner, name, n):
    """Devuelve (ready_at, runs, main_updates, truncated) o None si la consulta falla."""
    commits, ready, truncated, cur = [], None, False, None
    while True:
        r = run_gh(PR_QUERY, {"o": owner, "r": name, "n": n, "cc": cur})
        try:
            pr = r["data"]["repository"]["pullRequest"]
            if cur is None:
                tl = pr["timelineItems"]
                truncated = truncated or tl["pageInfo"]["hasNextPage"]
                ready = next((t["createdAt"] for t in tl["nodes"] if t["__typename"] == "ReadyForReviewEvent"), None)
            for c in pr["commits"]["nodes"]:
                commits.append(c["commit"])
                cs = c["commit"]["checkSuites"]
                truncated = truncated or cs["pageInfo"]["hasNextPage"] or any(
                    s["checkRuns"]["pageInfo"]["hasNextPage"] for s in cs["nodes"])
            more = pr["commits"]["pageInfo"]
        except (TypeError, KeyError):
            return None
        if not more["hasNextPage"]:
            break
        cur = more["endCursor"]
    # AC-6: sin evento READY_FOR_REVIEW, ready queda None; `report` excluye la PR con motivo. Nunca createdAt.
    runs = [{"check": cr["name"], "sha": c["oid"], "ts": cr["completedAt"]}
            for c in commits for cs in c["checkSuites"]["nodes"] for cr in cs["checkRuns"]["nodes"]]
    # Heuristica declarada: puesta al dia = commit de merge de main en la rama. Las reescrituras no cuentan.
    ups = sum(1 for c in commits if c["message"].startswith(("Merge branch 'main'", "Merge remote-tracking")))
    return ready, runs, ups, truncated


NAME_QUERY = """query($o:String!,$r:String!){repository(owner:$o,name:$r){nameWithOwner}}"""


def empty_is_real(owner, name):
    """La busqueda con el nombre antiguo de un repo renombrado devuelve cero sin error: comprobar el nombre."""
    r = run_gh(NAME_QUERY, {"o": owner, "r": name})
    try:
        current = r["data"]["repository"]["nameWithOwner"]
    except (TypeError, KeyError):
        print("error: consulta a GitHub fallida", file=sys.stderr)
        return False
    if current.lower() != f"{owner}/{name}".lower():
        print(f"error: el repositorio ahora es {current}; repite con --repo {current}", file=sys.stderr)
        return False
    return True


def cmd_fetch(a):
    owner, _, name = a.repo.partition("/")
    prs, cur = [], None
    while True:
        r = run_gh(LIST_QUERY, {"q": f"repo:{a.repo} is:pr is:closed closed:>={a.since}", "c": cur})
        try:
            s = r["data"]["search"]
            nodes, more = s["nodes"], s["pageInfo"]
        except (TypeError, KeyError):
            print("error: consulta a GitHub fallida", file=sys.stderr)
            return 2
        for n in nodes:
            if not n:
                continue
            d = fetch_pr(owner, name, n["number"])
            if d is None:
                print("error: consulta a GitHub fallida", file=sys.stderr)
                return 2
            prs.append({"number": n["number"], "ready_at": d[0], "merged_at": n["mergedAt"],
                        "closed_at": n["closedAt"], "main_updates": d[2], "runs": d[1], "truncated": d[3]})
        if not more["hasNextPage"]:
            break
        cur = more["endCursor"]
    if not prs and not empty_is_real(owner, name):
        return 2
    with open(a.out, "w", encoding="utf-8") as f:
        json.dump({"prs": prs}, f, sort_keys=True)
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("report")
    r.add_argument("--github", required=True)
    r.add_argument("--cutoff-date", required=True)
    r.add_argument("--as-of", required=True)
    r.add_argument("--registry-dir")
    r.add_argument("--format", choices=("json", "md"), default="json")
    f = sub.add_parser("fetch")
    f.add_argument("--repo", required=True)
    f.add_argument("--since", required=True)
    f.add_argument("--out", required=True)
    a = ap.parse_args(argv)
    return cmd_report(a) if a.cmd == "report" else cmd_fetch(a)


if __name__ == "__main__":
    sys.exit(main())
