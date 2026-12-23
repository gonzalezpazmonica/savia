#!/usr/bin/env python3
"""usage-report.py — SE-380 §17: telemetría de uso LOCAL (metadata-only).

Agrega fuentes locales existentes sin contenido de conversación:
  - data/skill-invocations.jsonl (SPEC-SE-030: {ts, skill, command, session_id};
    también «timestamp», el campo de skill-feedback-log.sh)
  - output/router-decisions.jsonl (si existe)
Salida: output/usage-report.md. Sin red, sin N3+.

SE-409 S2: candidatas a DEPRECATED = skills sin uso en los últimos N días (90).
Solo propone; no borra ni edita nada. Falla cerrado: no hay candidatas si el
registro no empieza antes de la ventana, si no anota nada dentro de ella o si deja
más de 14 días seguidos sin anotar (contando hasta --as-of). Una skill más nueva
que la ventana o de antigüedad desconocida (git) tampoco lo es. Mismo --as-of,
mismo árbol y mismo registro dan el mismo informe.
"""
from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from collections import Counter
from datetime import date, datetime, timedelta, timezone

# Con más días seguidos sin ninguna anotación, el anotador se da por parado.
MAX_GAP_DAYS = 14


def read_jsonl(path: str) -> tuple[list, int]:
    """Devuelve (registros, líneas ilegibles)."""
    if not os.path.exists(path):
        return [], 0
    out, bad = [], 0
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError:
                rec = None
            if isinstance(rec, dict):
                out.append(rec)
            else:
                bad += 1
    return out, bad


def day_of(ts) -> date | None:
    try:
        parsed = datetime.fromisoformat(str(ts).replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo:
        parsed = parsed.astimezone(timezone.utc)
    return parsed.date()


def added_days(root: str, paths: list) -> dict:
    """Fecha del primer commit que añade cada ruta; sin historia, ausente."""
    try:
        log = subprocess.run(
            ["git", "-C", root, "log", "--no-renames", "--diff-filter=A",
             "--format=@%cI", "--name-only", "--", *paths],
            capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return {}
    out, current = {}, None
    for line in log.splitlines():
        if line.startswith("@"):
            current = day_of(line[1:])
        elif line and current and (line not in out or current < out[line]):
            out[line] = current
    return out


def registry_skills(root: str) -> dict:
    """{nombre: ruta} de las skills activas del registry."""
    path = os.path.join(root, ".scm", "registry.json")
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as fh:
        caps = json.load(fh)["capabilities"]
    skills = {}
    for c in caps:
        if c["kind"] != "skill" or c.get("status") in ("deprecated", "retired"):
            continue
        # id: skill:.claude/skills/<nombre>/SKILL; el log guarda <nombre>.
        parts = c["id"].split(":", 1)[1].split("/")
        name = parts[-2] if parts[-1] == "SKILL" and len(parts) > 1 else parts[-1]
        skills[name] = c.get("source", "")
    return skills


def coverage_problem(days: set, cutoff: date, as_of: date) -> str:
    """Motivo por el que el registro no cubre [cutoff, as_of]; vacío si la cubre."""
    if not days:
        return "el registro está vacío o no existe"
    if min(days) > cutoff:
        return f"el registro empieza el {min(days)} y hace falta que cubra desde {cutoff}"
    inside = sorted(d for d in days if d >= cutoff)
    if not inside:
        return f"el registro no anota nada desde {cutoff}"
    points = [cutoff, *inside, as_of]
    for before, after in zip(points, points[1:]):
        if (after - before).days > MAX_GAP_DAYS:
            return (f"el registro tiene un hueco de {(after - before).days} días "
                    f"entre {before} y {after}")
    return ""


def positive(value: str) -> int:
    number = int(value)
    if number < 1:
        raise argparse.ArgumentTypeError("debe ser >= 1")
    return number


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--days", type=positive, default=90,
                        help="ventana sin uso (por defecto 90)")
    parser.add_argument("--as-of", type=date.fromisoformat,
                        default=datetime.now(tz=timezone.utc).date(),
                        help="fecha de corte YYYY-MM-DD (por defecto hoy, UTC)")
    args = parser.parse_args()
    cutoff = args.as_of - timedelta(days=args.days)

    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    # SE-501 AC-11: el registry es D (no versionado). Sin catálogo no hay nada que
    # evaluar: error, nunca «0 candidatas».
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    sys.dont_write_bytecode = True
    import derived_canon
    gone = derived_canon.ensure(root, [".scm/registry.json"])
    skills = {} if gone else registry_skills(root)
    if not skills:
        why = "registry ausente o sin verificar" if gone else "registry sin skills activas"
        print(f"usage-report: No determinable: {why} — {derived_canon.ENSURE_HINT}",
              file=sys.stderr)
        return 2

    inv, bad = read_jsonl(os.path.join(root, "data", "skill-invocations.jsonl"))
    router, _ = read_jsonl(os.path.join(root, "output", "router-decisions.jsonl"))

    per_skill, last_used, undated, days = Counter(), {}, set(), set()
    for r in inv:
        sk = str(r.get("skill") or "unknown")
        # skill-usage-tracker.py escribe «ts»; skill-feedback-log.sh, «timestamp».
        day = day_of(r.get("ts") or r.get("timestamp") or "")
        if day is None:
            bad += 1
            undated.add(sk)
            continue
        if day > args.as_of:
            continue
        days.add(day)
        per_skill[sk] += 1
        last_used[sk] = max(day, last_used.get(sk, day))

    unused = sorted(s for s in skills
                    if s not in undated and (s not in last_used or last_used[s] < cutoff))
    problem = coverage_problem(days, cutoff, args.as_of)
    candidates, recent = [], []
    if not problem:
        added = added_days(root, sorted({skills[s] for s in unused}))
        for s in unused:
            day = added.get(skills[s])
            (candidates if day and day <= cutoff else recent).append(s)

    lines = ["# Usage Report local (SE-380)", "",
             f"Corte: {args.as_of} · ventana: {args.days} días · "
             f"invocaciones hasta el corte: {sum(per_skill.values())} · "
             f"skills activas: {len(skills)} · decisiones router: {len(router)}",
             f"Líneas ilegibles o sin fecha: {bad}", "",
             "## Uso registrado", "",
             "| skill | invocaciones | último uso |", "|---|---|---|"]
    for sk, n in sorted(per_skill.items(), key=lambda kv: (-kv[1], kv[0])):
        lines.append(f"| {sk} | {n} | {last_used[sk]} |")

    lines += ["", f"## Candidatas a DEPRECATED (sin uso en {args.days} días)", "",
              f"Cobertura exigida dentro de la ventana y hasta el corte: hueco máximo "
              f"admitido: {MAX_GAP_DAYS} días entre anotaciones.", ""]
    if problem:
        lines.append(f"No determinable: {problem}. Sin candidatas.")
        summary = "candidatas no determinable (registro insuficiente)"
    else:
        lines += [f"- {s}" for s in candidates] or ["(ninguna)"]
        summary = f"{len(candidates)} candidatas"
        if recent:
            lines += ["", "## Fuera de la lista: nuevas o de antigüedad desconocida", ""]
            lines += [f"- {s}" for s in recent]
    lines += ["", "Propuesta, no decisión: nada se borra ni se cambia. El registro "
              "solo ve lo que se anotó en esta copia; una skill leída a mano no "
              "cuenta. Las de emergencia o recuperación se usan poco por diseño."]

    outdir = os.path.join(root, "output")
    os.makedirs(outdir, exist_ok=True)
    with open(os.path.join(outdir, "usage-report.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"usage-report: {sum(per_skill.values())} invocaciones, {summary} → output/usage-report.md")
    return 0


if __name__ == "__main__":
    sys.exit(main())
