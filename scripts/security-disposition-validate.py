#!/usr/bin/env python3
"""Valida el veredicto tripartito de security-judge y security-auditor.

Cada hallazgo puede llevar `disposition: confirmed | not_actionable | needs_review`:
  - confirmed:      exige `path` con source, control y sink en formato fichero:línea.
  - needs_review:   exige `proof_gaps` con al menos un texto no vacío que nombre
                    el hecho concreto que cambiaría el veredicto.
  - not_actionable: exige `counter_evidence` con fichero:línea y descripción
                    (control efectivo, componente ausente); revisión humana de fondo.
                    y sigue apareciendo en el informe: nunca se descarta en silencio.

Un informe sin ningún `disposition` es el formato antiguo: pasa con aviso.
Un informe mixto (unos con y otros sin) falla: el formato no se adopta a medias.

Uso: security-disposition-validate.py <informe.json|yaml> [--expect-ids ID,ID]
  --expect-ids: ids que el juez examinó; cada uno debe aparecer en `findings`
                (un not_actionable no puede desaparecer del informe).
Salida: 0 válido (los avisos van a stdout), 1 veredicto inválido (o contenido
ilegible), 2 uso o fichero que no se puede leer.

Idea adaptada de openai/codex-security (Apache-2.0); reimplementada, sin
dependencias de ese proyecto. Política de cobertura:
docs/rules/domain/review-agents-reporting-policy.md.
"""
import json
import re
import sys

DISPOSITIONS = ("confirmed", "not_actionable", "needs_review")
LOC = re.compile(r"[\w./@+-]+:\d+")
PATH_KEYS = ("source", "control", "sink")


def load(path):
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    try:
        return json.loads(text)
    except json.JSONDecodeError as exc_json:
        try:
            import yaml
        except ImportError:
            raise ValueError(f"no es JSON ({exc_json}) y PyYAML no está disponible")
        try:
            return yaml.safe_load(text)
        except yaml.YAMLError as exc:
            raise ValueError(f"ni JSON ni YAML válido: {exc}")


def nonblank(value):
    return isinstance(value, str) and value.strip() != ""


def check_finding(f, label):
    errs = []
    disp = f.get("disposition")
    if disp not in DISPOSITIONS:
        return [f"{label}: disposition '{disp}' fuera de {list(DISPOSITIONS)}"]
    if disp == "confirmed":
        p = f.get("path")
        if not isinstance(p, dict):
            errs.append(f"{label}: confirmed exige path con source/control/sink en fichero:línea")
        else:
            for k in PATH_KEYS:
                v = p.get(k)
                if not (isinstance(v, str) and LOC.fullmatch(v.strip())):
                    errs.append(f"{label}: path.{k} sin fichero:línea ({v!r})")
    elif disp == "needs_review":
        gaps = f.get("proof_gaps")
        if not (isinstance(gaps, list) and any(nonblank(g) for g in gaps)):
            errs.append(f"{label}: needs_review exige proof_gaps con un hecho concreto que falta")
    else:  # not_actionable
        evidence = f.get("counter_evidence")
        loc = LOC.search(evidence) if isinstance(evidence, str) else None
        if not loc or not evidence[:loc.start()].strip() and not evidence[loc.end():].strip():
            errs.append(f"{label}: not_actionable exige counter_evidence con fichero:línea y descripción")
    return errs


def validate(report, expect_ids):
    errs, warns = [], []
    findings = report.get("findings") if isinstance(report, dict) else None
    if not isinstance(findings, list):
        return ["el informe no tiene lista 'findings'"], warns
    if any(not isinstance(f, dict) for f in findings):
        return ["'findings' contiene entradas que no son objetos"], warns

    with_disp = [f for f in findings if "disposition" in f]
    if findings and not with_disp:
        warns.append("aviso: informe sin disposition (formato antiguo); migrar a veredicto tripartito")
    elif with_disp and len(with_disp) != len(findings):
        errs.append("informe mixto: todos los hallazgos deben llevar disposition")

    for i, f in enumerate(findings):
        if "disposition" in f:
            errs += check_finding(f, str(f.get("id", f"#{i + 1}")))

    if expect_ids:
        present = {str(f.get("id")) for f in findings}
        for missing in expect_ids:
            if missing not in present:
                errs.append(f"{missing}: examinado pero ausente del informe (no se descarta en silencio)")

    summary = report.get("summary")
    if isinstance(summary, dict) and "not_actionable" in summary:
        n = sum(1 for f in findings if f.get("disposition") == "not_actionable")
        if summary["not_actionable"] != n:
            errs.append(f"summary.not_actionable={summary['not_actionable']} no coincide con {n} hallazgos")
    return errs, warns


def main(argv):
    args = argv[1:]
    expect = []
    if "--expect-ids" in args:
        i = args.index("--expect-ids")
        if i + 1 >= len(args):
            print("error: --expect-ids requiere valor", file=sys.stderr)
            return 2
        expect = [x for x in args[i + 1].split(",") if x]
        del args[i:i + 2]
    if len(args) != 1:
        print(__doc__.split("\n\n")[0] + "\nUso: security-disposition-validate.py <informe> [--expect-ids ID,ID]",
              file=sys.stderr)
        return 2
    try:
        report = load(args[0])
    except OSError as exc:
        print(f"error: no se puede leer la entrada: {exc}")
        return 2
    except ValueError as exc:
        print(f"error: {exc}")
        return 1
    errs, warns = validate(report, expect)
    for w in warns:
        print(w)
    for e in errs:
        print(f"error: {e}")
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
