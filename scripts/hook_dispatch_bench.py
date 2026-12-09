#!/usr/bin/env python3
"""SE-510 S1/D4 — banco de latencia por llamada a una herramienta.

Versiona las órdenes A1-A3 del Apéndice A de la spec SE-510:
  counts  A1: registros de hook por evento y, para Bash/Edit/Write/Read,
              los que se disparan en PreToolUse y PostToolUse.
  run     A2/A3: lanza los hooks PreToolUse de una herramienta en serie y/o
              en paralelo; pared por vuelta y CPU (user+sys de los hijos,
              vía os.wait4), entrada distinta en cada vuelta y HOME aislado.
  check   D4: compara un resultado con config/hook-call-budget.json.

Fallo cerrado: settings, presupuesto o resultados ausentes o inválidos -> 2.
check: 0 dentro de presupuesto, 1 fuera.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import time
import uuid

TOOLS = ("Bash", "Edit", "Write", "Read")
BUDGET_KEYS = (
    "wall_p95_ms_max",
    "parallel_baseline_wall_ms",
    "parallel_regression_max",
    "serial_baseline_cpu_ms",
    "cpu_reduction_min",
)
HOOK_TIMEOUT_S = 30.0


class BenchError(Exception):
    """Error de entrada: el banco falla cerrado con exit 2."""


def load_json(path: str, what: str):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except FileNotFoundError:
        raise BenchError(f"{what} no existe: {path}")
    except (OSError, ValueError) as exc:
        raise BenchError(f"{what} ilegible: {path}: {exc}")


def load_settings(path: str) -> dict:
    data = load_json(path, "settings")
    hooks = data.get("hooks") if isinstance(data, dict) else None
    if not isinstance(hooks, dict):
        raise BenchError(f"settings sin bloque hooks: {path}")
    return hooks


def matcher_hits(matcher, tool: str) -> bool:
    if matcher in (None, "", "*"):
        return True
    try:
        return re.fullmatch(str(matcher), tool) is not None
    except re.error:
        return False


def groups_for(hooks: dict, event: str, tool: str):
    for group in hooks.get(event) or []:
        if isinstance(group, dict) and matcher_hits(group.get("matcher"), tool):
            yield group


def counts(hooks: dict) -> dict:
    events = {ev: sum(len(g.get("hooks") or []) for g in groups if isinstance(g, dict))
              for ev, groups in hooks.items() if isinstance(groups, list)}
    per_tool = {
        tool: {ev: sum(len(g.get("hooks") or []) for g in groups_for(hooks, ev, tool))
               for ev in ("PreToolUse", "PostToolUse")}
        for tool in TOOLS
    }
    return {"events": events, "total": sum(events.values()), "per_tool": per_tool}


def commands_for(hooks: dict, event: str, tool: str) -> list[str]:
    out = []
    for group in groups_for(hooks, event, tool):
        for h in group.get("hooks") or []:
            if isinstance(h, dict) and h.get("type", "command") == "command" and h.get("command"):
                out.append(h["command"])
    return out


def make_input(tool: str, project: str, rnd: int) -> str:
    """Entrada distinta en cada vuelta: repeat-tool-guard bloquea la tercera idéntica."""
    nonce = f"{rnd}-{uuid.uuid4().hex[:8]}"
    path = os.path.join(project, f".bench-{nonce}.txt")
    if tool == "Bash":
        tin = {"command": f"ls -d /tmp/bench-{nonce}"}
    elif tool == "Edit":
        tin = {"file_path": path, "old_string": f"a{nonce}", "new_string": f"b{nonce}"}
    elif tool == "Write":
        tin = {"file_path": path, "content": f"bench {nonce}\n"}
    else:
        tin = {"file_path": path}
    return json.dumps({"session_id": f"bench-{nonce}", "cwd": project,
                       "hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": tin})


def _reap(pid: int, deadline: float):
    """Espera al hijo con os.wait4 (rusage incluye sus descendientes esperados)."""
    while True:
        got, status, ru = os.wait4(pid, os.WNOHANG)
        if got == pid:
            return os.waitstatus_to_exitcode(status), ru.ru_utime + ru.ru_stime
        if time.monotonic() > deadline:
            try:
                os.kill(pid, 9)
            except ProcessLookupError:
                pass
            _, status, ru = os.wait4(pid, 0)
            return -9, ru.ru_utime + ru.ru_stime
        time.sleep(0.002)


def _spawn(cmd: str, payload: str, env: dict, cwd: str):
    proc = subprocess.Popen(cmd, shell=True, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, env=env, cwd=cwd)
    try:
        proc.stdin.write(payload.encode())
        proc.stdin.close()
    except BrokenPipeError:
        pass
    return proc


def one_round(cmds, payload, env, cwd, parallel: bool):
    codes, cpu = [], 0.0
    t0 = time.monotonic()
    if parallel:
        procs = [_spawn(c, payload, env, cwd) for c in cmds]
        # Plazo común desde el lanzamiento: si cada hook contara 30 s desde que se
        # le espera, dos colgados darían 60 s de pared en vez de 30.
        deadline = time.monotonic() + HOOK_TIMEOUT_S
        for p in procs:
            code, c = _reap(p.pid, deadline)
            p.returncode = code
            codes.append(code)
            cpu += c
    else:
        for cmd in cmds:
            p = _spawn(cmd, payload, env, cwd)
            code, c = _reap(p.pid, time.monotonic() + HOOK_TIMEOUT_S)
            p.returncode = code
            codes.append(code)
            cpu += c
    return (time.monotonic() - t0) * 1000.0, cpu * 1000.0, codes


def p95(samples) -> float:
    s = sorted(samples)
    return float(s[max(0, math.ceil(0.95 * len(s)) - 1)])


def summarize(walls, cpus, codes) -> dict:
    blocks = sum(1 for rc in codes if rc == 2)
    return {"wall_ms": [round(w, 2) for w in walls], "cpu_ms": [round(c, 2) for c in cpus],
            "wall_p95_ms": round(p95(walls), 2), "wall_mean_ms": round(sum(walls) / len(walls), 2),
            "cpu_mean_ms": round(sum(cpus) / len(cpus), 2), "exit2": blocks,
            "nonzero": sum(1 for rc in codes if rc != 0)}


def run(args) -> dict:
    hooks = load_settings(args.settings)
    project = os.path.abspath(args.project_dir)
    if not os.path.isdir(project):
        raise BenchError(f"project-dir no existe: {project}")
    if args.rounds < 1:
        raise BenchError("rounds debe ser >= 1")
    cmds = commands_for(hooks, "PreToolUse", args.tool)
    modes = ("serial", "parallel") if args.mode == "both" else (args.mode,)
    result = {"tool": args.tool, "rounds": args.rounds, "hooks": len(cmds)}
    with tempfile.TemporaryDirectory(prefix="hook-bench-home-") as home:
        env = dict(os.environ, HOME=home, CLAUDE_PROJECT_DIR=project)
        for mode in modes:
            walls, cpus, codes = [], [], []
            for rnd in range(args.rounds):
                w, c, rc = one_round(cmds, make_input(args.tool, project, rnd), env, project,
                                     parallel=(mode == "parallel"))
                walls.append(w)
                cpus.append(c)
                codes.extend(rc)
            result[mode] = summarize(walls, cpus, codes)
    return result


def _num(d: dict, key: str, what: str) -> float:
    v = d.get(key)
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        raise BenchError(f"{what}: falta o no es número: {key}")
    return float(v)


def check(args) -> int:
    budget = load_json(args.budget, "presupuesto")
    if not isinstance(budget, dict):
        raise BenchError("presupuesto: no es un objeto")
    b = {k: _num(budget, k, "presupuesto") for k in BUDGET_KEYS}
    results = load_json(args.results, "resultados")
    m = results.get(args.key) if isinstance(results, dict) else None
    if not isinstance(m, dict):
        raise BenchError(f"resultados sin la medida «{args.key}»")
    walls = m.get("wall_ms")
    if not isinstance(walls, list) or not walls or not all(
            isinstance(w, (int, float)) and not isinstance(w, bool) for w in walls):
        raise BenchError("resultados sin muestras de pared (wall_ms)")
    cpu = _num(m, "cpu_mean_ms", "resultados")
    wall95 = p95(walls)
    reg_max = b["parallel_baseline_wall_ms"] * (1 + b["parallel_regression_max"])
    cpu_max = b["serial_baseline_cpu_ms"] * (1 - b["cpu_reduction_min"])
    rows = [
        ("wall_p95", wall95 <= b["wall_p95_ms_max"], f"{wall95:.1f} ms <= {b['wall_p95_ms_max']:.0f} ms"),
        ("regresión frente al paralelo", wall95 <= reg_max, f"{wall95:.1f} ms <= {reg_max:.1f} ms"),
        ("cpu", cpu <= cpu_max, f"{cpu:.1f} ms <= {cpu_max:.1f} ms"),
    ]
    for name, ok, detail in rows:
        print(f"{'PASA ' if ok else 'FALLA'} {name}: {detail}")
    return 0 if all(ok for _, ok, _ in rows) else 1


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="hook-dispatch-bench.sh", description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    default_settings = os.path.join(os.getcwd(), ".claude", "settings.json")
    c = sub.add_parser("counts")
    c.add_argument("--settings", default=default_settings)
    r = sub.add_parser("run")
    r.add_argument("--settings", default=default_settings)
    r.add_argument("--project-dir", default=os.getcwd())
    r.add_argument("--tool", choices=TOOLS, default="Bash")
    r.add_argument("--rounds", type=int, default=3)
    r.add_argument("--mode", choices=("serial", "parallel", "both"), default="both")
    r.add_argument("--json", action="store_true")
    k = sub.add_parser("check")
    k.add_argument("--budget", default=os.path.join(os.getcwd(), "config", "hook-call-budget.json"))
    k.add_argument("--results", required=True)
    k.add_argument("--key", default="dispatcher",
                   help="medida a comparar dentro de resultados (por defecto «dispatcher»)")
    args = ap.parse_args(argv)
    try:
        if args.cmd == "counts":
            print(json.dumps(counts(load_settings(args.settings)), ensure_ascii=False))
            return 0
        if args.cmd == "run":
            res = run(args)
            if args.json:
                print(json.dumps(res, ensure_ascii=False))
            else:
                print(f"{res['tool']}: {res['hooks']} hooks PreToolUse, {res['rounds']} vueltas")
                for mode in ("serial", "parallel"):
                    if mode in res:
                        m = res[mode]
                        print(f"  {mode:8} pared p95 {m['wall_p95_ms']:.1f} ms · media "
                              f"{m['wall_mean_ms']:.1f} ms · CPU media {m['cpu_mean_ms']:.1f} ms · "
                              f"exit2 {m['exit2']}")
            return 0
        return check(args)
    except BenchError as exc:
        print(f"hook-dispatch-bench: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
