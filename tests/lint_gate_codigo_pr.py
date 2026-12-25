#!/usr/bin/env python3
"""L7 — lint de gates que ejecutan código de la propia PR.

Por cada workflow que se dispara con pull_request o pull_request_target, lista los pasos
`run:` que ejecutan un scripts/* desde el checkout de la PR (bash|sh|python3|source scripts/…,
./scripts/…, $GITHUB_WORKSPACE/scripts/…). Una PR que toque ese guion rebaja el gate que la juzga.

Seguro: el paso escribe la versión de la base de ese guion sobre su ruta antes de cualquier otra orden
(`git show "$BASE_SHA:<guion>" > <guion>` u `origin/${{ github.base_ref }}:<guion>`); traerla a otro sitio
y ejecutar la del checkout es hallazgo (ejecutar la copia traída no lo es: no invoca el checkout),
o el job no tiene en la raíz un checkout de la PR (pull_request_target sin ref de la cabeza,
checkout con ref de la base, o sin checkout en la raíz).

Salida: una línea `workflow:job:paso:guion` por hallazgo y el conteo de lo analizado (L8).
Códigos: 0 sin hallazgos nuevos · 1 hallazgos nuevos · 2 entrada ilegible (falla cerrado).
"""
import argparse
import json
import pathlib
import re
import sys

try:
    import yaml
except ImportError:  # sin PyYAML no se puede mirar: falla cerrado
    print("ERROR: falta PyYAML (python3-yaml); no se analiza nada", file=sys.stderr)
    sys.exit(2)

REPO = pathlib.Path(__file__).resolve().parent.parent
PR_EVENTS = ("pull_request", "pull_request_target")
SCRIPT = r"""["']?(?:\$\{?GITHUB_WORKSPACE\}?/|\./)?(scripts/[\w.\-/]+)"""
INVOCATION = re.compile(
    r"""(?:^|[\s;&|(`])(?:(?:bash|sh|python3?|source|\.)\s+(?:-\S+\s+)*""" + SCRIPT + r")"
    r"""|(?:^|[\s;&|(`"'])\./(scripts/[\w.\-/]+)"""
    r"""|\$\{?GITHUB_WORKSPACE\}?/(scripts/[\w.\-/]+)"""
)
HEAD_REF = re.compile(r"head|refs/pull/|github\.sha|merge_commit")
BASE_REF = re.compile(r"base\.sha|base\.ref|base_ref")
HEADER = ("workflow", "job", "paso", "guion", "obligatorio")


class Malformed(Exception):
    pass


def triggers(doc):
    on = doc.get(True, doc.get("on"))
    if isinstance(on, str):
        return {on}
    if isinstance(on, (list, dict)):
        return {str(k) for k in on}
    raise Malformed("sin `on:` legible")


def pr_events_of(cond, events):
    """Eventos de PR de `events` que la condición no excluye a ciencia cierta.

    `!= 'X'` excluye solo X (nombre exacto: `!= 'pull_request_target'` no saca
    a pull_request); `== 'X'` restringe a los eventos nombrados."""
    if cond is None or isinstance(cond, bool):
        return set(events) if cond is not False else set()
    cond = str(cond)
    live = set(events) - set(re.findall(r"event_name\s*!=\s*'([\w-]+)'", cond))
    eqs = re.findall(r"event_name\s*==\s*'([\w-]+)'", cond)
    return live & set(eqs) if eqs else live


def base_loaded(run, script):
    """True si el paso deja el guion de la base en su ruta del checkout antes de cualquier otra orden.

    Solo cuentan las órdenes iniciales (comentarios, `set …` y `git show <base>:<guion> > <guion>`): con
    cualquier otra por delante no se puede saber que la carga ocurra antes de la ejecución, ni siempre."""
    s = re.escape(script)
    overwrite = re.compile(
        r"""git show ["']?(?:\$\{?BASE_SHA\}?|origin/\$\{\{\s*github\.base_ref\s*\}\}):""" + s
        + r"""["']?\s*>\|?\s*["']?(?:\$\{?GITHUB_WORKSPACE\}?/|\./)?""" + s + r"""["']?""")
    for cmd in re.split(r"[\n;]", run):
        cmd = cmd.strip()
        if overwrite.fullmatch(cmd):
            return True
        if cmd and not cmd.startswith("#") and not re.fullmatch(r"set [-+\w ]+", cmd):
            break
    return False


def root_checkout_is_pr(steps, default_is_base):
    """True si el job deja en la raíz del workspace el árbol de la PR."""
    pr_root = False
    for st in steps:
        uses = str(st.get("uses", ""))
        if "actions/checkout" not in uses:
            continue
        w = st.get("with") or {}
        if not isinstance(w, dict):
            raise Malformed("`with:` de checkout no es un mapa")
        if str(w.get("path", ".")).strip("./") != "":
            continue
        ref = str(w.get("ref", ""))
        if ref:
            pr_root = bool(HEAD_REF.search(ref)) or not BASE_REF.search(ref)
        else:
            pr_root = not default_is_base
    return pr_root


def scripts_in(run):
    found = []
    for line in str(run).splitlines():
        if line.lstrip().startswith("#"):
            continue
        for m in INVOCATION.finditer(line):
            s = next(g for g in m.groups() if g)
            if s not in found:
                found.append(s)
    return found


def analyse(wf_dir):
    files = sorted(p for p in pathlib.Path(wf_dir).glob("*.y*ml") if p.suffix in (".yml", ".yaml"))
    if not files:
        raise Malformed(f"{wf_dir}: no hay workflows")
    stats = {"workflows": 0, "jobs": 0, "jobs_fuera": 0, "pasos": 0}
    findings = []
    for p in files:
        try:
            doc = yaml.safe_load(p.read_text(encoding="utf-8"))
            if not isinstance(doc, dict):
                raise Malformed("la raíz no es un mapa")
            trig = triggers(doc)
            if not trig & set(PR_EVENTS):
                continue
            jobs = doc.get("jobs")
            if not isinstance(jobs, dict):
                raise Malformed("`jobs:` no es un mapa")
            stats["workflows"] += 1
            for jid, job in jobs.items():
                if not isinstance(job, dict):
                    raise Malformed(f"job {jid} no es un mapa")
                live = pr_events_of(job.get("if"), trig & set(PR_EVENTS))
                if not live:
                    stats["jobs_fuera"] += 1
                    continue
                default_is_base = "pull_request" not in live
                stats["jobs"] += 1
                steps = job.get("steps") or []
                if not isinstance(steps, list) or not all(isinstance(s, dict) for s in steps):
                    raise Malformed(f"job {jid}: `steps:` no es una lista de mapas")
                stats["pasos"] += len(steps)
                if not root_checkout_is_pr(steps, default_is_base):
                    continue
                for i, st in enumerate(steps, 1):
                    run = st.get("run")
                    if run is None or not pr_events_of(st.get("if"), live):
                        continue
                    paso = str(st.get("name") or f"#{i}")
                    for s in scripts_in(run):
                        if base_loaded(str(run), s):
                            continue
                        findings.append((p.name, str(jid), paso, s, str(job.get("name") or jid)))
        except (yaml.YAMLError, Malformed, UnicodeDecodeError) as e:
            raise Malformed(f"{p.name}: {e}") from e
    return findings, stats


def required_checks(path):
    if path is None:
        return None
    data = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
    names = set()

    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k in ("required_status_checks", "contexts", "checks") and isinstance(v, list):
                    for c in v:
                        if isinstance(c, str):
                            names.add(c)
                        elif isinstance(c, dict) and ("context" in c or "name" in c):
                            names.add(str(c.get("context", c.get("name"))))
                walk(v)
        elif isinstance(o, list):
            for v in o:
                walk(v)

    walk(data)
    return names


def default_rules():
    cands = sorted((REPO / ".github" / "rulesets").glob("*.json"))
    return cands[0] if cands else None


def load_baseline(path):
    rows = set()
    for n, line in enumerate(pathlib.Path(path).read_text(encoding="utf-8").splitlines(), 1):
        # «#» al inicio: causa de las entradas que siguen; una entrada comentada no congela nada.
        if not line.strip() or line.startswith("#") or n == 1 and line.split("\t")[0] == "workflow":
            continue
        cols = line.split("\t")
        if len(cols) != len(HEADER):
            raise Malformed(f"lista base línea {n}: {len(cols)} columnas, se esperan {len(HEADER)}")
        rows.add(tuple(cols[:4]))
    return rows


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--workflows", default=str(REPO / ".github" / "workflows"))
    ap.add_argument("--baseline", help="TSV congelado; solo fallan los hallazgos que no estén en él")
    ap.add_argument("--emit-baseline", action="store_true", help="imprime la lista base TSV y sale 0")
    ap.add_argument("--rules", help="JSON de reglas de rama (ruleset o protección) con los checks obligatorios")
    a = ap.parse_args()
    try:
        findings, st = analyse(a.workflows)
        req = required_checks(a.rules or default_rules())
        base = load_baseline(a.baseline) if a.baseline else None
    except (Malformed, OSError, json.JSONDecodeError) as e:
        print(f"ERROR: {e}", file=sys.stderr)
        return 2
    summary = (f"workflows analizados: {st['workflows']} · jobs analizados: {st['jobs']} · "
               f"jobs fuera de PR: {st['jobs_fuera']} · pasos analizados: {st['pasos']} · "
               f"hallazgos: {len(findings)}")
    if a.emit_baseline:
        print("\t".join(HEADER))
        for wf, jid, paso, s, jname in findings:
            ob = "desconocido" if req is None else ("si" if jname in req or jid in req else "no")
            print("\t".join((wf, jid, paso, s, ob)))
        print(summary, file=sys.stderr)
        if req is None:
            print("obligatorio: desconocido (no hay fichero de reglas de rama)", file=sys.stderr)
        return 0
    rc = 0
    keys = set()
    for wf, jid, paso, s, _ in findings:
        keys.add((wf, jid, paso, s))
        if base is not None and (wf, jid, paso, s) in base:
            print(f"base  {wf}:{jid}:{paso}:{s}")
        else:
            print(f"NUEVO {wf}:{jid}:{paso}:{s}")
            rc = 1
    for k in sorted((base or set()) - keys):
        print(f"RESUELTO (ya no aparece; actualizar la lista base) {':'.join(k)}")
    print(summary)
    return rc


if __name__ == "__main__":
    sys.exit(main())
