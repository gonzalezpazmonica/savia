#!/usr/bin/env python3
"""ci-preflight-clean.py — lee del workflow de CI lo que el preflight necesita reproducir.

No copia nada a mano: todo sale del job de CI que ejecuta ci-select-bats.sh.

Salida (JSON en stdout):
  versions   versiones fijadas por CI: bats, node, bun, python (None si CI no la fija)
  select_env variables de entorno de los pasos de selección/ejecución dinámica de BATS
  steps      pasos con suites BATS explícitas: {name, env, suites, strict}
             strict = el paso exige runtime (SAVIA_REQUIRE_TS, *_STRICT): un skip allí es un fallo.

Uso: ci-preflight-clean.py <workflow.yml>
"""
import json
import re
import sys

try:
    import yaml
except ImportError:  # el preflight degrada a WARN, nunca inventa valores
    print(json.dumps({"error": "PyYAML no disponible"}))
    sys.exit(0)

STRICT_KEY = re.compile(r"(REQUIRE|STRICT)", re.I)
SUITE = re.compile(r"(?<![\w./-])((?:tests/)[\w./-]+\.bats)\b")


def find_job(jobs):
    """El job que ejecuta ci-select-bats.sh es el que CI usa para las suites afectadas."""
    for job_id, job in jobs.items():
        for step in job.get("steps", []):
            if "ci-select-bats.sh" in str(step.get("run", "")):
                return job_id, job
    return None, None


def stringify(env):
    return {str(k): str(v) for k, v in (env or {}).items() if "${{" not in str(v)}


def main():
    with open(sys.argv[1], encoding="utf-8") as fh:
        wf = yaml.safe_load(fh)
    job_id, job = find_job(wf.get("jobs", {}))
    if job is None:
        print(json.dumps({"error": "ningún job de CI usa ci-select-bats.sh"}))
        return
    base_env = {**stringify(wf.get("env")), **stringify(job.get("env"))}
    versions = {"bats": None, "node": None, "bun": None, "python": None}
    select_env, steps = dict(base_env), []
    for step in job.get("steps", []):
        run = str(step.get("run", ""))
        with_ = step.get("with") or {}
        uses = str(step.get("uses", ""))
        if "setup-node" in uses and "node-version" in with_:
            versions["node"] = str(with_["node-version"])
        if "setup-bun" in uses and "bun-version" in with_:
            versions["bun"] = str(with_["bun-version"])
        if "setup-python" in uses and "python-version" in with_:
            versions["python"] = str(with_["python-version"])
        m = re.search(r"--branch\s+v?([\d.]+)\s+\S*bats-core", run)
        if m:
            versions["bats"] = m.group(1)
        env = {**base_env, **stringify(step.get("env"))}
        if "ci-select-bats.sh" in run:
            select_env.update(stringify(step.get("env")))
            continue
        suites = SUITE.findall(run.replace("\\\n", " "))
        if suites and re.search(r"(^|[\s;&|])bats\s", run):
            steps.append({
                "name": str(step.get("name", "")),
                "env": env,
                "suites": sorted(set(suites)),
                "strict": any(STRICT_KEY.search(k) for k in env),
            })
    print(json.dumps({"job": job_id, "versions": versions,
                      "select_env": select_env, "steps": steps}))


main()
