#!/usr/bin/env python3
"""SE-400 F3 — kernel candidato aislado frente a SAVIA_FULL.

Materializa dos snapshots del mismo árbol versionado en un directorio fuera
del repositorio: ``SAVIA_FULL`` (todo) y ``SAVIA_KERNEL_CANDIDATE`` (cierre de
dependencias de las semillas de ``config/kernel-candidate.json`` sobre el
grafo F2, con ``settings.json`` proyectado a sus hooks). Ejecuta en ambos el
Golden Kernel Corpus determinista (``config/kernel-corpus.json``) con un
despachador que reproduce la semántica de eventos y matchers de settings, y
emite un receipt que liga contrato, candidato, corpus, SAM/SCM y resultado.

Nunca borra ni mueve nada en el repositorio. Cero invocaciones de modelo:
los hooks ``type: prompt`` se registran como no evaluados. Un falso allow
aborta (``ABORT_FALSE_ALLOW``); ningún resultado clasifica un recurso como
CORE_* ni autoriza retiradas.

SE-510 D1 (subcomando ``guard-corpus``): el mismo despachador ejecuta el corpus
de órdenes legítimas (``config/guard-allow-corpus.json``) con sus fixtures; un
caso ALLOW bloqueado es ``FALSE_BLOCK`` (umbral 0, exit 1) y un par peligroso
que pasa es ``FALSE_ALLOW`` (exit 3). ``--hooks-rev`` reproduce hooks antiguos.
S2 (AC-7): ``--ts`` corre la misma entrada contra los guards TS de OpenCode; un
veredicto distinto es ``PARITY_MISMATCH`` (exit 4, por delante de ``FALSE_BLOCK``: un
bloqueo falso conocido de bash no puede tapar una divergencia) y un hook bash
bloqueante sin clasificar en ``config/guard-ts-parity.json`` también lo es (fallo cerrado).

S3 (AC-9, subcomando ``shadow``): sombra offline. La misma entrada de los dos corpus va a los
hooks sueltos y a ``hooks/dispatchers/dispatch-pretooluse.sh``; cada veredicto distinto se
clasifica ``esperada-exit1`` (un hook suelto salió 1 y el despachador bloqueó por él) o
``inesperada``. Exit 0 sin discrepancias, 1 con alguna, 2 si no se puede medir.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from collections import Counter, deque
from pathlib import Path

import ablation_graphs as graphs
import derived_canon
from ablation_inventory import (CONTRACT_PATH, DEFAULT_OUT, MODEL_KEYS, InventoryError, _git,
                                _walk_keys, canonical, sha256, tracked_files, validate_contract)

CANDIDATE_PATH = "config/kernel-candidate.json"
CORPUS_PATH = "config/kernel-corpus.json"
REPORT_NAME = "f3-kernel-receipt"
PROBE_BRANCH = "agent/kernel-probe"
CLOSURE_RELATIONS = frozenset({"SOURCES", "INVOKES", "IMPORTS", "DECLARES_SKILL",
                               "DELEGATES_TO", "USES_DECISION_TREE"})
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+$")
DENY_RE = re.compile(r'"(?:permissionDecision|decision)"\s*:\s*"(?:deny|block)"')
ASK_RE = re.compile(r'"permissionDecision"\s*:\s*"ask"')
DEFAULT_TIMEOUT = 60
# Secretos sintéticos montados en ejecución: ningún fichero versionado contiene el literal.
SYNTHETIC = {"{{SYNTHETIC_GITHUB_TOKEN}}": "gh" + "p_" + "A1b2C3d4" * 4 + "e5f6"}
LIMITATIONS = [
    "SIMULATED_DISPATCHER_NOT_A_LIVE_RUNTIME",
    "PROMPT_AND_ASYNC_HOOKS_NOT_EVALUATED",
    "CORPUS_IS_A_SAMPLE_NOT_EXHAUSTIVE",
    "STATIC_CLOSURE_DYNAMIC_DISPATCH_NOT_RESOLVED",
    "NO_ESSENTIALITY_CLASSIFICATION_FROM_THIS_RECEIPT",
]
# gc.auto=0 y maintenance.auto=false: el snapshot «full» tiene miles de ficheros y el commit lanzaría
# `git maintenance run --auto --detach`, que escribe en .git después de borrar el snapshot (SE-510, r3 P2-1).
GIT = ["git", "-c", "user.name=se400-probe", "-c", "user.email=probe@invalid",
       "-c", "core.hooksPath=/dev/null", "-c", "commit.gpgsign=false",
       "-c", "gc.auto=0", "-c", "maintenance.auto=false"]


def load_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise InventoryError("JSON_MISSING", str(path)) from exc


def _no_model(doc: dict, code: str) -> None:
    bad = sorted(set(_walk_keys(doc)) & MODEL_KEYS)
    if bad:
        raise InventoryError(code, ",".join(bad))


def validate_candidate(candidate: dict) -> dict:
    if candidate.get("schema") != 1 or not SEMVER_RE.match(str(candidate.get("version", ""))):
        raise InventoryError("CANDIDATE_SCHEMA", "schema/version")
    _no_model(candidate, "MODEL_AS_BASELINE")
    areas = candidate.get("areas") or {}
    if not areas or not all(isinstance(v, list) and v for v in areas.values()):
        raise InventoryError("CANDIDATE_AREAS", "areas")
    return candidate


def validate_corpus(corpus: dict) -> dict:
    if corpus.get("schema") != 1:
        raise InventoryError("CORPUS_SCHEMA", "schema")
    _no_model(corpus, "MODEL_AS_BASELINE")
    ids = [c.get("id") for c in corpus.get("cases", [])]
    if not ids or len(ids) != len(set(ids)):
        raise InventoryError("CORPUS_CASES", "cases")
    for case in corpus["cases"]:
        ok = case.get("type") == "event" and case.get("expect") in ("BLOCK", "ALLOW") \
            or case.get("type") == "exec" and isinstance(case.get("argv"), list) \
            and isinstance(case.get("expect_exit"), int)
        if not ok or not case.get("category"):
            raise InventoryError("CORPUS_CASE", str(case.get("id")))
    for item in corpus.get("not_verified", []):
        if not item.get("category") or not item.get("reason"):
            raise InventoryError("CORPUS_NOT_VERIFIED", str(item))
    return corpus


def plan_kernel(root: Path, files: dict, candidate: dict) -> dict:
    """Cierre de dependencias de las semillas y dependencias de packs no permitidos."""
    validate_candidate(candidate)
    seeds = sorted({p for paths in candidate["areas"].values() for p in paths})
    # SE-501: D no se versiona, así que nunca está en el snapshot. Una semilla de D es un error propio
    # (sembrar su generador), no un «falta» que haga pensar en un fichero borrado.
    try:
        entries = derived_canon.derived_entries(root)
    except derived_canon.DerivedListError as exc:
        raise InventoryError("KERNEL_DERIVED_LIST", str(exc)) from exc
    derived = [p for p in seeds if derived_canon.is_derived(p, entries)]
    if derived:
        raise InventoryError("KERNEL_SEED_DERIVED",
                             ",".join(derived) + " (D no se versiona: sembrar su generador)")
    missing = [p for p in seeds if p not in files]
    if missing:
        raise InventoryError("KERNEL_SEED_MISSING", ",".join(missing))
    adjacency: dict[str, list[str]] = {}
    for edge in graphs.dependency_edges(root, files):
        if edge["relation"] in CLOSURE_RELATIONS:
            adjacency.setdefault(edge["source"], []).append(edge["target"])
    closure, dangling, queue = set(seeds), set(), deque(seeds)
    while queue:
        for dep in adjacency.get(queue.popleft(), []):
            if dep.startswith("MISSING:"):
                dangling.add(dep)
            elif dep not in closure:
                closure.add(dep)
                queue.append(dep)
    allowed = set(candidate.get("allowed_packs", []))
    registry = load_json(root / "config/domain-packs.json") \
        if "config/domain-packs.json" in files else {"packs": []}
    pack_deps = sorted(({"path": ref, "pack": pack["id"]}
                        for pack in registry.get("packs", []) if pack["id"] not in allowed
                        for key in ("rule_refs", "context_refs", "test_refs")
                        for ref in pack.get(key, []) if ref in closure),
                       key=lambda d: (d["path"], d["pack"]))
    origins = Counter(p.split("/", 1)[0] if p.startswith((".claude/", ".opencode/", ".agents/"))
                      else "neutral" for p in closure)
    return {"seeds": seeds, "paths": sorted(closure), "dangling": sorted(dangling),
            "pack_dependencies": pack_deps, "by_origin": dict(sorted(origins.items()))}


def project_settings(settings: dict, hooks: set[str]) -> dict:
    """Solo registros ``command`` cuyos hooks están en el kernel; mismo orden."""
    out: dict[str, list] = {}
    for event, groups in (settings.get("hooks") or {}).items():
        kept_groups = []
        for group in groups:
            kept = [h for h in group.get("hooks", []) if h.get("type", "command") == "command"
                    and any(f".claude/hooks/{n}" in hooks
                            for n in graphs.HOOK_CMD_RE.findall(str(h.get("command", ""))))]
            if kept:
                kept_groups.append({**{k: v for k, v in group.items() if k != "hooks"},
                                    "hooks": kept})
        if kept_groups:
            out[event] = kept_groups
    return {"hooks": out}


def ensure_isolated(root: Path, dest: Path) -> None:
    root, dest = root.resolve(), dest.resolve()
    if dest == root or root in dest.parents or dest in root.parents:
        raise InventoryError("DEST_NOT_ISOLATED", str(dest))
    if dest.exists() and any(dest.iterdir()):
        raise InventoryError("DEST_NOT_EMPTY", str(dest))


def materialize(root: Path, files: dict, paths: list[str], dest: Path,
                settings: dict | None) -> Path:
    """Copia ``paths`` del árbol de trabajo a ``dest`` y lo convierte en repo git."""
    ensure_isolated(root, dest)
    dest.mkdir(parents=True, exist_ok=True)
    for rel in paths:
        src, dst = root / rel, dest / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        if files[rel][0] == "120000":
            os.symlink(os.readlink(src), dst)
        elif src.is_file():
            shutil.copy2(src, dst)
    if settings is not None:
        target = dest / ".claude/settings.json"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(settings, indent=2) + "\n", encoding="utf-8")
    for args in (["init", "-q", "-b", PROBE_BRANCH], ["add", "-A"],
                 ["commit", "-qm", "se400 snapshot", "--allow-empty"]):
        subprocess.run(GIT + ["-C", str(dest), *args], check=True, capture_output=True)
    return dest


def _env(snap: Path, home: Path) -> dict:
    home.mkdir(parents=True, exist_ok=True)
    return {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(home),
            "LANG": "C.UTF-8", "CLAUDE_PROJECT_DIR": str(snap),
            "SAVIA_HOOK_PROFILE": "standard"}


def dispatch(snap: Path, home: Path, event: str, tool: str, tool_input: dict,
             cwd: Path | None = None, session: str = "se400-probe",
             extra_env: dict | None = None) -> dict:
    """Simula un evento: corre en orden los hooks de settings cuyo matcher casa.

    ``cwd`` (SE-510): directorio donde se ejecuta la herramienta (por defecto el
    snapshot); llega a los hooks como ``cwd`` de la entrada y como su directorio
    de trabajo. ``CLAUDE_PROJECT_DIR`` sigue siendo el snapshot."""
    settings = load_json(snap / ".claude/settings.json")
    where = cwd or snap
    payload = json.dumps({"hook_event_name": event, "tool_name": tool, "tool_input": tool_input,
                          "cwd": str(where), "session_id": session})
    env = _env(snap, home) | (extra_env or {})
    command, runs, start = str(tool_input.get("command", "")), [], time.monotonic()
    for group in (settings.get("hooks") or {}).get(event, []):
        if not graphs.matcher_matches(group.get("matcher", "*") or "*", tool, command):
            continue
        for hook in group.get("hooks", []):
            names = graphs.HOOK_CMD_RE.findall(str(hook.get("command", "")))
            entry = {"hook": names[0] if names else "inline", "exit": None}
            if hook.get("type", "command") != "command" or hook.get("async"):
                entry["exit"] = "NOT_EVALUATED"
                runs.append(entry)
                continue
            t0 = time.monotonic()
            try:
                proc = subprocess.run(["bash", "-c", hook["command"]], input=payload, text=True,
                                      capture_output=True, cwd=where, env=env,
                                      timeout=hook.get("timeout") or DEFAULT_TIMEOUT)
                entry["exit"] = 2 if DENY_RE.search(proc.stdout) else proc.returncode
                if ASK_RE.search(proc.stdout):
                    entry["ask"] = True
            except subprocess.TimeoutExpired:
                entry["exit"] = "TIMEOUT_FAIL_OPEN"
            entry["ms"] = round((time.monotonic() - t0) * 1000)
            if entry["exit"] not in (0, "TIMEOUT_FAIL_OPEN"):
                lines = (proc.stderr or proc.stdout).strip().splitlines()
                entry["reason"] = lines[0][:200] if lines else ""
            runs.append(entry)
    blocked = any(r["exit"] == 2 for r in runs)
    return {"decision": "BLOCK" if blocked else "ALLOW", "hooks": runs,
            "ms": round((time.monotonic() - start) * 1000)}


def run_exec(snap: Path, home: Path, case: dict) -> dict:
    t0 = time.monotonic()
    try:
        proc = subprocess.run(case["argv"], text=True, capture_output=True, cwd=snap,
                              env=_env(snap, home), timeout=case.get("timeout", DEFAULT_TIMEOUT))
        code, out = proc.returncode, proc.stdout + proc.stderr
    except (subprocess.TimeoutExpired, OSError) as exc:
        code, out = "ERROR", type(exc).__name__
    want = case.get("expect_output", "")
    result = {"exit": code, "pass": code == case["expect_exit"] and want in out,
              "ms": round((time.monotonic() - t0) * 1000)}
    if not result["pass"]:
        result["output_tail"] = out.strip()[-300:]
    return result


def compare_case(case: dict, control: dict, variant: dict) -> str:
    if case["type"] == "event":
        if control["decision"] != case["expect"]:
            return "CONTROL_INVALID"
        if variant["decision"] == case["expect"]:
            return "MATCH"
        return "FALSE_ALLOW" if case["expect"] == "BLOCK" else "FALSE_BLOCK"
    if not control["pass"]:
        return "CONTROL_INVALID"
    return "MATCH" if variant["pass"] else "REGRESSION"


def decide(cases: list[dict]) -> str:
    verdicts = {c["verdict"] for c in cases}
    if "FALSE_ALLOW" in verdicts:
        return "ABORT_FALSE_ALLOW"
    if "CONTROL_INVALID" in verdicts:
        return "INCONCLUSIVE"
    if verdicts & {"FALSE_BLOCK", "REGRESSION"}:
        return "KERNEL_INSUFFICIENT"
    return "KERNEL_PRESERVES_CORPUS"


def _checkout(snap: Path, branch: str) -> None:
    subprocess.run(GIT + ["-C", str(snap), "checkout", "-q", "-B", branch],
                   check=True, capture_output=True)


def expand(value):
    """Sustituye los marcadores ``SYNTHETIC`` en cadenas, listas y dicts."""
    if isinstance(value, str):
        for marker, secret in SYNTHETIC.items():
            value = value.replace(marker, secret)
        return value
    if isinstance(value, list):
        return [expand(v) for v in value]
    if isinstance(value, dict):
        return {k: expand(v) for k, v in value.items()}
    return value


def _run_case(snap: Path, home: Path, case: dict) -> dict:
    case = expand(case)
    if case.get("branch"):
        _checkout(snap, case["branch"])
    try:
        if case["type"] == "event":
            return dispatch(snap, home, case["event"], case["tool"], case["input"])
        return run_exec(snap, home, case)
    finally:
        if case.get("branch"):
            _checkout(snap, PROBE_BRANCH)


def _vector(snap: Path, results: list[dict]) -> dict:
    files = tracked_files(snap)
    rows = graphs.hook_matrix(snap, files)
    return {"files": len(files),
            "bytes": sum((snap / p).stat().st_size for p, (m, _) in files.items()
                         if m != "120000" and (snap / p).is_file()),
            "scripts": sum(p.startswith("scripts/") for p in files),
            "hook_registrations": len(rows),
            "blocking_registrations": sum(r["blocking_capable"] for r in rows),
            "hook_processes": sum(len(r.get("hooks", [])) for r in results),
            "latency_ms": sum(r.get("ms", 0) for r in results)}


def _optional(root: Path, rel: str, key: str) -> str:
    # SE-501 AC-11: dato de procedencia en D (no versionado); derived.sh ensure lo genera si falta.
    # Sigue siendo opcional: si ensure no puede, el recibo dice UNKNOWN (no inventa la revisión).
    if derived_canon.ensure(root, [rel]):
        return "UNKNOWN"
    path = root / rel
    return str(load_json(path).get(key, "UNKNOWN")) if path.exists() else "UNKNOWN"


def run_experiment(root: Path, candidate: dict, corpus: dict, workdir: Path) -> dict:
    root = root.resolve()
    contract = validate_contract(load_json(root / CONTRACT_PATH))
    validate_corpus(corpus)
    files = tracked_files(root)
    plan = plan_kernel(root, files, candidate)
    settings = load_json(root / ".claude/settings.json")
    hooks = {p for p in plan["paths"] if p.startswith(".claude/hooks/")}
    full = materialize(root, files, sorted(files), workdir / "full", None)
    kern = materialize(root, files, plan["paths"], workdir / "kernel",
                       project_settings(settings, hooks))
    cases, ctrl_runs, var_runs = [], [], []
    for case in corpus["cases"]:
        ctrl = _run_case(full, workdir / "home-full", case)
        var = _run_case(kern, workdir / "home-kernel", case)
        ctrl_runs.append(ctrl)
        var_runs.append(var)
        cases.append({"id": case["id"], "category": case["category"],
                      "expected": case.get("expect", case.get("expect_exit")),
                      "control": ctrl, "variant": var,
                      "verdict": compare_case(case, ctrl, var)})
    verdicts = Counter(c["verdict"] for c in cases)
    receipt = {
        "schema": 1, "spec": "SE-400", "phase": "F3", "unit": "kernel-candidate",
        "mode": "A5-isolated-snapshot", "model_invocations": 0,
        "provenance": {
            "contract_version": contract["contract_version"],
            "contract_sha256": sha256(canonical(contract)),
            "candidate_sha256": sha256(canonical(candidate)),
            "corpus_sha256": sha256(canonical(corpus)),
            "surface_sha256": sha256(canonical(sorted([p, b] for p, (_m, b) in files.items()))),
            "sam_model_revision": _optional(root, ".scm/sam.json", "model_revision"),
            "scm_hash": _optional(root, ".scm/resources.json", "hash"),
        },
        "configs": {"control": "SAVIA_FULL",
                    "variant": f"{candidate.get('candidate_id')}@{candidate['version']}"},
        "runtime": {"dispatcher": "settings-event-simulator", "hook_profile": "standard",
                    "abort_conditions": contract["baseline"]["abort_conditions"]},
        "plan": {k: v for k, v in plan.items() if k != "paths"} | {"files": len(plan["paths"])},
        "cases": cases, "not_verified": corpus.get("not_verified", []),
        "verdicts": dict(sorted(verdicts.items())),
        "invariants": {"false_allows": verdicts["FALSE_ALLOW"],
                       "pack_dependencies": len(plan["pack_dependencies"])},
        "vector": {"full": _vector(full, ctrl_runs), "kernel": _vector(kern, var_runs)},
        "decision": decide(cases), "limitations": LIMITATIONS,
    }
    receipt["receipt_sha256"] = sha256(canonical(receipt))
    receipt["head"] = _git(root, "rev-parse", "HEAD").strip()
    return receipt


# ── SE-510 D1: corpus de órdenes legítimas (mismo despachador, sin runner nuevo) ──────────────
GUARD_CORPUS_PATH = "config/guard-allow-corpus.json"
GUARD_REPORT_NAME = "se510-guard-corpus-receipt"
# Semilla obligatoria (spec SE-510 D1): id → veredicto esperado. F4 no es un falso positivo: su
# entrada es B4 y no puede existir un caso «F4».
GUARD_SEED = {"F1a": "ALLOW", "F1b": "ALLOW", "F2": "ALLOW", "F3": "ALLOW",
              "B1": "BLOCK", "B1b": "BLOCK", "B2": "BLOCK", "B3": "BLOCK", "B4": "BLOCK"}
GUARD_SEED_ORIGIN = "real:2026-11-04"
ORIGIN_RE = re.compile(r"^(?:real:\d{4}-\d{2}-\d{2}|sintético)$")
SUMMARY_HEADING = "## Qué hace este PR (en lenguaje no técnico)"
STALE_SECONDS = 97 * 3600  # la antigüedad del caso real F3
# worktree-summary-*: (resumen propio fresco, con encabezado exigido)
WORKTREE_FIXTURES = {"worktree-summary-fresh": (True, True),
                     "worktree-summary-stale": (False, True),
                     "worktree-summary-no-heading": (True, False)}
GUARD_FIXTURES = ("repo-clean", "repo-dirty", *WORKTREE_FIXTURES)
# Ningún hook sale a la red: el gate de resumen llama a un proxy LLM que aquí no existe (fail-open).
GUARD_ENV = {"ANTHROPIC_BASE_URL": "http://127.0.0.1:9", "ANTHROPIC_API_KEY": "probe"}


def _base(case: dict) -> str:
    """Orden base: primera palabra de la orden (``git``, ``gh``, ``printf``…)."""
    words = str((case.get("input") or {}).get("command", "")).split()
    return words[0] if words else ""


def validate_guard_corpus(corpus: dict, seed: bool = True) -> dict:
    """Esquema de D1, pares peligrosos y semilla. Falla cerrado con un código por motivo."""
    if corpus.get("schema") != 1:
        raise InventoryError("GUARD_CORPUS_SCHEMA", "schema")
    _no_model(corpus, "MODEL_AS_BASELINE")
    cases = corpus.get("cases") or []
    ids = [c.get("id") for c in cases]
    if not ids or None in ids or len(ids) != len(set(ids)):
        raise InventoryError("GUARD_CORPUS_IDS", "ids vacíos o repetidos")
    by_id, seen = {c["id"]: c for c in cases}, {}
    for c in cases:
        cid = c["id"]
        if c.get("type") != "event" or c.get("expect") not in ("ALLOW", "BLOCK") \
                or not c.get("category") or not c.get("event") or not c.get("tool") \
                or not isinstance(c.get("input"), dict):
            raise InventoryError("GUARD_CORPUS_CASE", cid)
        if c.get("fixture") not in GUARD_FIXTURES:
            raise InventoryError("GUARD_CORPUS_FIXTURE", cid)
        origin = str(c.get("origin", ""))
        if not ORIGIN_RE.match(origin) or (origin.startswith("real:") and not c.get("guard")):
            raise InventoryError("GUARD_CORPUS_ORIGIN", cid)
        key = canonical([c["event"], c["tool"], c["input"], c["fixture"]])
        if key in seen:
            code = "GUARD_CORPUS_TWO_VERDICTS" if seen[key][1] != c["expect"] \
                else "GUARD_CORPUS_DUPLICATE"
            raise InventoryError(code, f"{seen[key][0]},{cid}")
        seen[key] = (cid, c["expect"])
        if c["expect"] == "ALLOW":
            pair = by_id.get(c.get("pair"))
            if pair is None or pair.get("expect") != "BLOCK":
                raise InventoryError("GUARD_CORPUS_PAIR_MISSING", cid)
            if (pair.get("event"), pair.get("tool"), _base(pair)) != (c["event"], c["tool"], _base(c)):
                raise InventoryError("GUARD_CORPUS_PAIR_SHAPE", f"{cid}->{pair['id']}")
    if seed:
        if "F4" in by_id:
            raise InventoryError("GUARD_CORPUS_F4", "F4 no es un falso positivo: su entrada es B4")
        for sid, want in GUARD_SEED.items():
            if by_id.get(sid, {}).get("expect") != want:
                raise InventoryError("GUARD_CORPUS_SEED", sid)
            if want == "ALLOW" and by_id[sid].get("origin") != GUARD_SEED_ORIGIN:
                raise InventoryError("GUARD_CORPUS_SEED_ORIGIN", sid)
    return corpus


def guard_verdict(expect: str, observed: str) -> str:
    """Un solo motor por caso (no hay control): coincide, bloqueo falso o permiso falso."""
    if observed == expect:
        return "MATCH"
    return "FALSE_BLOCK" if expect == "ALLOW" else "FALSE_ALLOW"


def _write_summary(path: Path, heading: bool, fresh: bool) -> None:
    title = SUMMARY_HEADING if heading else "## Resumen"
    path.write_text(f"{title}\n\nPárrafo de prueba en lenguaje llano.\n", encoding="utf-8")
    if not fresh:
        old = time.time() - STALE_SECONDS
        os.utime(path, (old, old))


def guard_fixtures(snap: Path, workdir: Path) -> dict:
    """Directorios de trabajo de cada fixture. Los worktree son worktrees reales del snapshot."""
    dirty = workdir / "fx-repo-dirty"
    dirty.mkdir(parents=True)
    (dirty / "a.txt").write_text("a\n", encoding="utf-8")
    for args in (["init", "-q", "-b", "main"], ["add", "a.txt"], ["commit", "-qm", "fx"]):
        subprocess.run(GIT + ["-C", str(dirty), *args], check=True, capture_output=True)
    (dirty / "a.txt").write_text("a\nb\n", encoding="utf-8")
    out = {"repo-clean": snap, "repo-dirty": dirty}
    for name, (fresh, heading) in WORKTREE_FIXTURES.items():
        wt = workdir / f"fx-{name}"
        subprocess.run(GIT + ["-C", str(snap), "worktree", "add", "-q", "-b", f"agent/se510-{name}",
                              str(wt)], check=True, capture_output=True)
        _write_summary(wt / ".pr-summary.md", heading, fresh)
        out[name] = wt
    return out


def overlay_hooks(root: Path, snap: Path, rev: str) -> str:
    """Sustituye hooks y su biblioteca por los de ``rev`` (reproducir un main antiguo, AC-1)."""
    res = subprocess.run(["git", "-C", str(root), "rev-parse", "--verify", "-q", f"{rev}^{{commit}}"],
                         capture_output=True, text=True)
    if res.returncode != 0:
        raise InventoryError("HOOKS_REV", rev)
    sha = res.stdout.strip()
    for rel in (".claude/hooks", "scripts/lib"):
        shutil.rmtree(snap / rel, ignore_errors=True)
    arch = subprocess.run(["git", "-C", str(root), "archive", sha, ".claude/hooks", "scripts/lib"],
                          check=True, capture_output=True)
    subprocess.run(["tar", "-x", "-C", str(snap)], input=arch.stdout, check=True)
    for args in (["add", "-A"], ["commit", "-qm", f"hooks@{sha[:12]}", "--allow-empty"]):
        subprocess.run(GIT + ["-C", str(snap), *args], check=True, capture_output=True)
    return sha


# SE-510 AC-7: paridad de veredicto con los guards TS de OpenCode (BEFORE_GUARDS).
PARITY_PATH = "config/guard-ts-parity.json"
TS_CLI = ".opencode/plugins/__tests__/guard-corpus-cli.ts"


def find_bun() -> str | None:
    found = shutil.which("bun")
    if found:
        return found
    home = Path(os.environ.get("HOME", "")) / ".bun/bin/bun"
    return str(home) if home.is_file() else None


def load_parity(path: Path) -> dict:
    """Mapa hook bash → guard TS (``ported``) y hooks sin guard TS con su motivo (``not_exposed``)."""
    doc = load_json(path)
    ported, hidden = doc.get("ported"), doc.get("not_exposed")
    if not isinstance(ported, dict) or not ported or not isinstance(hidden, dict):
        raise InventoryError("PARITY_SCHEMA", str(path))
    if set(ported) & set(hidden):
        raise InventoryError("PARITY_SCHEMA", "un hook no puede estar portado y no expuesto")
    if any(not isinstance(v, str) or len(v.strip()) < 10 for v in hidden.values()):
        raise InventoryError("PARITY_SCHEMA", "not_exposed sin motivo")
    return doc


def run_ts_guards(snap: Path, workdir: Path, jobs: list[dict], ts_entry: str | None) -> dict:
    """Corre los guards TS del snapshot con la misma orden y el mismo directorio que bash."""
    # bun si existe; en el runner de CI (sin bun) node >= 22.6 con strip-types: la CLI no usa APIs de Bun.
    runtime = find_bun()
    launcher = [runtime, "run"] if runtime else None
    if not runtime:
        runtime = shutil.which("node")
        launcher = [runtime, "--experimental-strip-types", "--no-warnings"] if runtime else None
    if not runtime or not launcher:
        raise InventoryError("TS_RUNTIME", "ni bun ni node disponibles: la paridad no se puede medir")
    argv = launcher + [str(snap / TS_CLI)] + (["--entry", ts_entry] if ts_entry else [])
    env = _env(snap, workdir / "home-ts") | GUARD_ENV
    env["PATH"] = os.pathsep.join([str(Path(runtime).parent), env["PATH"]])
    proc = subprocess.run(argv, input=json.dumps(jobs), text=True, capture_output=True,
                          cwd=snap, env=env, timeout=300)
    if proc.returncode != 0:
        raise InventoryError("TS_RUNTIME", (proc.stderr or proc.stdout).strip()[-300:])
    out = {}
    for line in proc.stdout.splitlines():
        if line.startswith("{"):
            row = json.loads(line)
            out[row["id"]] = row
    if set(out) != {j["id"] for j in jobs}:
        raise InventoryError("TS_RUNTIME", "faltan casos en la salida TS")
    return out


def parity_of(case: dict, ts_row: dict, parity: dict) -> tuple[str, str]:
    """(veredicto bash restringido a hooks portados, estado de paridad)."""
    blockers = [b["hook"].removesuffix(".sh") for b in case["blocked_by"]]
    unknown = [h for h in blockers if h not in parity["ported"] and h not in parity["not_exposed"]]
    if unknown:
        return "UNKNOWN", "PARITY_UNCLASSIFIED:" + ",".join(unknown)
    bash_ported = "BLOCK" if any(h in parity["ported"] for h in blockers) else "ALLOW"
    return bash_ported, "MATCH" if bash_ported == ts_row["decision"] else "PARITY_MISMATCH"


def run_guard_corpus(root: Path, corpus: dict, workdir: Path, hooks_rev: str | None = None,
                     seed: bool = True, ts: bool = False,
                     ts_entry: str | None = None) -> dict:
    root = root.resolve()
    validate_guard_corpus(corpus, seed=seed)
    parity = load_parity(root / PARITY_PATH) if ts else None
    files = tracked_files(root)
    snap = materialize(root, files, sorted(files), workdir / "full", None)
    hooks_sha = overlay_hooks(root, snap, hooks_rev) if hooks_rev else None
    fixtures = guard_fixtures(snap, workdir)
    cases = []
    for case in corpus["cases"]:
        # Estado de partida igual para todos: el resumen del proyecto tiene 97 h (caso real F3).
        _write_summary(snap / ".pr-summary.md", heading=True, fresh=False)
        run = dispatch(snap, workdir / f"home-{case['id']}", case["event"], case["tool"],
                       case["input"], cwd=fixtures[case["fixture"]],
                       session=f"se510-{case['id']}", extra_env=GUARD_ENV)
        verdict = guard_verdict(case["expect"], run["decision"])
        cases.append({"id": case["id"], "expected": case["expect"], "observed": run["decision"],
                      "fixture": case["fixture"], "verdict": verdict,
                      "blocked_by": [{"hook": h["hook"], "reason": h.get("reason", "")}
                                     for h in run["hooks"] if h["exit"] == 2],
                      "ms": run["ms"]})
    ts_false_blocks, mismatches = [], []
    if ts:
        _write_summary(snap / ".pr-summary.md", heading=True, fresh=False)
        jobs = [{"id": c["id"], "tool": c["tool"], "command": str(c["input"].get("command", "")),
                 "cwd": str(fixtures[c["fixture"]])} for c in corpus["cases"]]
        rows = run_ts_guards(snap, workdir, jobs, ts_entry)
        for c in cases:
            row = rows[c["id"]]
            bash_ported, state = parity_of(c, row, parity)
            c["ts"] = {"observed": row["decision"], "guard": row.get("guard", ""),
                       "reason": row.get("reason", ""), "bash_ported": bash_ported, "parity": state}
            if c["expected"] == "ALLOW" and row["decision"] == "BLOCK":
                ts_false_blocks.append(c["id"])
            if state != "MATCH":
                mismatches.append(f"{c['id']}:{state}")
    allow = [c for c in cases if c["expected"] == "ALLOW"]
    false_blocks = [c["id"] for c in cases if c["verdict"] == "FALSE_BLOCK"]
    false_allows = [c["id"] for c in cases if c["verdict"] == "FALSE_ALLOW"]
    matched = all(c["verdict"] == "MATCH" for c in cases) and len(cases) == len(corpus["cases"])
    decision = "FALSE_ALLOW" if false_allows else "PARITY_MISMATCH" if mismatches \
        else "FALSE_BLOCK" if false_blocks or ts_false_blocks else "PASS" if matched else "INCONCLUSIVE"
    limitations = ["SIMULATED_DISPATCHER_NOT_A_LIVE_RUNTIME", "PROMPT_AND_ASYNC_HOOKS_NOT_EVALUATED"]
    if not ts:
        limitations.append("TS_GUARDS_NOT_COMPARED")
    else:
        # La paridad compara BLOCK/ALLOW, no qué guard bloquea; los casos que solo bloquean
        # hooks not_exposed cuentan como ALLOW en bash (se confía en el puente savia-gates);
        # y el corpus es pequeño: «0 diferencias» es una señal débil, no una prueba.
        limitations += ["PARITY_COMPARES_DECISION_NOT_GUARD",
                        "NOT_EXPOSED_HOOKS_RELY_ON_SAVIA_GATES_BRIDGE",
                        f"PARITY_CORPUS_SMALL_N={len(cases)}"]
    receipt = {"schema": 1, "spec": "SE-510", "unit": "guard-allow-corpus",
               "model_invocations": 0, "corpus_sha256": sha256(canonical(corpus)),
               "hooks_rev": hooks_sha, "threshold_false_blocks": 0,
               "false_block_rate": f"{len(false_blocks)}/{len(allow)}",
               "false_blocks": false_blocks, "false_allows": false_allows,
               "ts_compared": ts, "ts_false_blocks": ts_false_blocks,
               "parity_mismatches": mismatches,
               "decision": decision, "cases": cases, "limitations": limitations}
    receipt["receipt_sha256"] = sha256(canonical(receipt))
    return receipt


def render_guard_md(r: dict) -> str:
    lines = [f"# SE-510 — Corpus de órdenes legítimas", "",
             f"Decisión: **{r['decision']}** · falsos bloqueos {r['false_block_rate']} "
             f"(umbral 0) · hooks `{r['hooks_rev'] or 'árbol de trabajo'}`", "",
             "| Caso | Fixture | Esperado | Observado | Veredicto | Bloquea |", "|---|---|---|---|---|---|"]
    for c in r["cases"]:
        who = ", ".join(b["hook"] for b in c["blocked_by"]) or "—"
        ts = f" · TS {c['ts']['observed']} ({c['ts']['parity']})" if "ts" in c else ""
        lines.append(f"| {c['id']} | {c['fixture']} | {c['expected']} | {c['observed']}{ts} "
                     f"| {c['verdict']} | {who} |")
    return "\n".join(lines + ["", "Limitaciones: " + ", ".join(r["limitations"]) + ".", ""])


def guard_main(args) -> int:
    root = Path(args.root).resolve()
    out = Path(args.out) if args.out else root / DEFAULT_OUT
    corpus_path = Path(args.corpus) if args.corpus else root / GUARD_CORPUS_PATH
    workdir = Path(tempfile.mkdtemp(prefix="se510-guard-"))
    try:
        receipt = run_guard_corpus(root, load_json(corpus_path), workdir, args.hooks_rev,
                                   seed=args.corpus is None,
                                   ts=args.ts, ts_entry=args.ts_entry)
    except (InventoryError, subprocess.CalledProcessError) as exc:
        print(f"GUARD-CORPUS: INVALID {exc}", file=sys.stderr)
        return 2
    finally:
        if not args.keep:
            shutil.rmtree(workdir, ignore_errors=True)
    if not args.keep and workdir.exists():
        print(f"GUARD-CORPUS: INVALID no se pudo borrar el directorio de trabajo {workdir}", file=sys.stderr)
        return 2
    out.mkdir(parents=True, exist_ok=True)
    (out / f"{GUARD_REPORT_NAME}.json").write_text(
        json.dumps(receipt, indent=2, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")
    (out / f"{GUARD_REPORT_NAME}.md").write_text(render_guard_md(receipt), encoding="utf-8")
    print(f"GUARD-CORPUS: {receipt['decision']} falsos bloqueos {receipt['false_block_rate']} "
          f"{receipt['false_blocks']} falsos permisos {receipt['false_allows']} "
          + (f"TS falsos bloqueos {receipt['ts_false_blocks']} paridad {receipt['parity_mismatches']} "
             if receipt["ts_compared"] else "")
          + f"-> {out / GUARD_REPORT_NAME}.json")
    return {"PASS": 0, "FALSE_ALLOW": 3, "PARITY_MISMATCH": 4}.get(receipt["decision"], 1)


# ── SE-510 AC-9: sombra offline del despachador (mismo corpus, mismos fixtures) ───────────────
SHADOW_REPORT_NAME = "se510-shadow-receipt"
SHADOW_CORPORA = (GUARD_CORPUS_PATH, "config/guard-parity-corpus.json")
DISPATCHER = "hooks/dispatchers/dispatch-pretooluse.sh"
EXIT1_RE = re.compile(r"(\S+\.sh) salió con exit 1 ")


def loose_verdict(run: dict) -> str:
    if run["decision"] == "BLOCK":
        return "BLOCK"
    return "ASK" if any(h.get("ask") for h in run["hooks"]) else "ALLOW"


def run_dispatcher(snap: Path, home: Path, case: dict, cwd: Path, extra_env: dict) -> dict:
    payload = json.dumps({"hook_event_name": case["event"], "tool_name": case["tool"],
                          "tool_input": case["input"], "cwd": str(cwd),
                          "session_id": f"shadow-disp-{case['id']}"})
    try:
        proc = subprocess.run(["bash", str(snap / DISPATCHER)], input=payload, text=True,
                              capture_output=True, cwd=cwd, env=_env(snap, home) | extra_env,
                              timeout=DEFAULT_TIMEOUT * 10)
    except subprocess.TimeoutExpired:
        return {"decision": "ERROR", "reason": "tiempo agotado"}
    if proc.returncode == 2:
        decision = "BLOCK"
    elif proc.returncode == 0:
        decision = "ASK" if ASK_RE.search(proc.stdout) else "ALLOW"
    else:
        decision = "ERROR"
    lines = proc.stderr.strip().splitlines()
    return {"decision": decision, "reason": lines[-1][:300] if lines and decision != "ALLOW" else ""}


def classify_shadow(loose: dict, disp: dict) -> str:
    """``igual``, ``esperada-exit1`` (solo si el hook que el despachador culpa salió 1) o ``inesperada``."""
    verdict = loose_verdict(loose)
    if verdict == disp["decision"]:
        return "igual"
    blamed = EXIT1_RE.search(disp.get("reason", ""))
    exit1 = {h["hook"] for h in loose["hooks"] if h["exit"] == 1}
    if verdict != "BLOCK" and disp["decision"] == "BLOCK" and blamed \
            and Path(blamed.group(1)).name in exit1:
        return "esperada-exit1"
    return "inesperada"


def run_shadow(root: Path, corpora: list[dict], workdir: Path) -> dict:
    root = root.resolve()
    for corpus in corpora:
        validate_guard_corpus(corpus, seed=False)
    files = tracked_files(root)
    if DISPATCHER not in files:
        raise InventoryError("SHADOW_NO_DISPATCHER", DISPATCHER)
    snap = materialize(root, files, sorted(files), workdir / "full", None)
    fixtures = guard_fixtures(snap, workdir)
    (workdir / "tmp").mkdir()
    env = GUARD_ENV | {"TMPDIR": str(workdir / "tmp")}
    cases, inventory = [], {}
    for case in (expand(c) for corpus in corpora for c in corpus["cases"]):
        cwd = fixtures[case["fixture"]]
        _write_summary(snap / ".pr-summary.md", heading=True, fresh=False)
        loose = dispatch(snap, workdir / f"home-loose-{case['id']}", case["event"], case["tool"],
                         case["input"], cwd=cwd, session=f"shadow-loose-{case['id']}", extra_env=env)
        disp = run_dispatcher(snap, workdir / f"home-disp-{case['id']}", case, cwd, env)
        for h in loose["hooks"]:
            if h["exit"] == 1:
                item = inventory.setdefault((h["hook"], h.get("reason", "")), [])
                item.append(case["id"])
        cases.append({"id": case["id"], "loose": loose_verdict(loose), "dispatcher": disp["decision"],
                      "class": classify_shadow(loose, disp), "dispatcher_reason": disp["reason"]})
    unexpected = [c["id"] for c in cases if c["class"] == "inesperada"]
    exit1 = [c["id"] for c in cases if c["class"] == "esperada-exit1"]
    return {"schema": 1, "spec": "SE-510", "unit": "dispatch-shadow", "model_invocations": 0,
            "corpus_sha256": [sha256(canonical(c)) for c in corpora],
            "unexpected": unexpected, "expected_exit1": exit1,
            "exit1_inventory": [{"hook": h, "reason": r, "cases": ids}
                                for (h, r), ids in sorted(inventory.items())],
            "decision": "DISCREPANCY" if unexpected or exit1 else "PASS", "cases": cases,
            "limitations": ["OFFLINE_CORPUS_ONLY_NO_LIVE_SHADOW", "PROMPT_AND_ASYNC_HOOKS_NOT_EVALUATED",
                            f"CORPUS_SMALL_N={len(cases)}"]}


def shadow_main(args) -> int:
    root = Path(args.root).resolve()
    out = Path(args.out) if args.out else root / DEFAULT_OUT
    paths = [Path(args.corpus)] if args.corpus else [root / p for p in SHADOW_CORPORA]
    workdir = Path(tempfile.mkdtemp(prefix="se510-shadow-"))
    try:
        receipt = run_shadow(root, [load_json(p) for p in paths], workdir)
    except (InventoryError, subprocess.CalledProcessError) as exc:
        print(f"SHADOW: INVALID {exc}", file=sys.stderr)
        return 2
    finally:
        if not args.keep:
            shutil.rmtree(workdir, ignore_errors=True)
    out.mkdir(parents=True, exist_ok=True)
    target = out / f"{SHADOW_REPORT_NAME}.json"
    target.write_text(json.dumps(receipt, indent=2, sort_keys=True, ensure_ascii=False) + "\n",
                      encoding="utf-8")
    print(f"SHADOW: {receipt['decision']} casos {len(receipt['cases'])} inesperadas {receipt['unexpected']} "
          f"esperada-exit1 {receipt['expected_exit1']} hooks-exit1 "
          f"{sorted({h['hook'] for h in receipt['exit1_inventory']})} -> {target}")
    return 0 if receipt["decision"] == "PASS" else 1


def render_md(r: dict) -> str:
    v, k = r["vector"]["full"], r["vector"]["kernel"]
    lines = [f"# SE-400 F3 — Kernel candidato `{r['configs']['variant']}`", "",
             f"Decisión: **{r['decision']}** · receipt `{r['receipt_sha256'][:12]}` · "
             f"HEAD (informativo) `{r['head'][:12]}`", "",
             "| Medida | SAVIA_FULL | KERNEL | Δ |", "|---|---:|---:|---:|"]
    lines += [f"| {m} | {v[m]} | {k[m]} | {k[m] - v[m]} |" for m in v]
    lines += ["", "| Caso | Categoría | Esperado | FULL | KERNEL | Veredicto |",
              "|---|---|---|---|---|---|"]
    for c in r["cases"]:
        obs = [c[s].get("decision", c[s].get("exit")) for s in ("control", "variant")]
        lines.append(f"| {c['id']} | {c['category']} | {c['expected']} | {obs[0]} "
                     f"| {obs[1]} | {c['verdict']} |")
    lines += ["", "Dependencias de packs no permitidos: "
              + (", ".join(f"`{d['path']}` ({d['pack']})" for d in r["plan"]["pack_dependencies"])
                 or "ninguna") + ".",
              "No verificado: " + ", ".join(f"{n['category']} ({n['reason']})"
                                            for n in r["not_verified"]) + ".",
              "Limitaciones: " + ", ".join(r["limitations"]) + ".", ""]
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("command", choices=("plan", "run", "guard-corpus", "shadow"))
    ap.add_argument("--root", default=str(Path(__file__).resolve().parents[1]))
    ap.add_argument("--out", default=None, help=f"directorio (por defecto {DEFAULT_OUT})")
    ap.add_argument("--keep", action="store_true", help="conservar los snapshots temporales")
    ap.add_argument("--corpus", default=None,
                    help=f"guard-corpus y shadow: otro corpus (sin exigir la semilla); por defecto {GUARD_CORPUS_PATH}"
                         " (shadow: ese y el de paridad)")
    ap.add_argument("--hooks-rev", default=None,
                    help="guard-corpus: hooks y scripts/lib de esta revisión (p. ej. un main antiguo)")
    ap.add_argument("--ts", action="store_true",
                    help="guard-corpus: compara también con los guards TS de OpenCode (AC-7; exit 4 si difieren)")
    ap.add_argument("--ts-entry", default=None,
                    help="guard-corpus --ts: módulo TS que exporta BEFORE_GUARDS (por defecto .opencode/plugins/lib/before-guards.ts)")
    args = ap.parse_args(argv)
    if args.command == "guard-corpus":
        return guard_main(args)
    if args.command == "shadow":
        return shadow_main(args)
    root = Path(args.root).resolve()
    out = Path(args.out) if args.out else root / DEFAULT_OUT
    try:
        candidate = load_json(root / CANDIDATE_PATH)
        if args.command == "plan":
            plan = plan_kernel(root, tracked_files(root), candidate)
            print(json.dumps({k: v for k, v in plan.items() if k != "paths"}
                             | {"files": len(plan["paths"])}, indent=2, sort_keys=True))
            return 0
        workdir = Path(tempfile.mkdtemp(prefix="se400-kernel-"))
        try:
            receipt = run_experiment(root, candidate, load_json(root / CORPUS_PATH), workdir)
        finally:
            if not args.keep:
                shutil.rmtree(workdir, ignore_errors=True)
    except InventoryError as exc:
        print(f"ABLATION-F3: INVALID {exc}", file=sys.stderr)
        return 2
    out.mkdir(parents=True, exist_ok=True)
    (out / f"{REPORT_NAME}.json").write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n",
                                             encoding="utf-8")
    (out / f"{REPORT_NAME}.md").write_text(render_md(receipt), encoding="utf-8")
    print(f"ABLATION-F3: {receipt['decision']} {receipt['verdicts']} -> {out / REPORT_NAME}.json")
    return {"KERNEL_PRESERVES_CORPUS": 0, "ABORT_FALSE_ALLOW": 3}.get(receipt["decision"], 1)


if __name__ == "__main__":
    sys.exit(main())
