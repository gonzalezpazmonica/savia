#!/usr/bin/env python3
"""workflow-hmac-check.py — SE-501 AC-6 y AC-15: chequeo estático de workflows de GitHub Actions.

Uso:
  workflow-hmac-check.py pr-secrets <workflow.yml>...   AC-15/I3: ningún workflow disparado por
      pull_request, pull_request_target o workflow_run referencia CONFIDENTIALITY_HMAC_KEY ni expone
      todos los secretos (toJSON(secrets), secrets: inherit); ninguno declara
      pull_request_target junto a un checkout de la ref de la PR (AC-6).
  workflow-hmac-check.py main-audit <workflow.yml>       AC-6: el workflow de auditoría de main solo
      se dispara con push a main, sus permisos son exactamente contents: read (a nivel de workflow y de
      cada job), no referencia secrets., y cada acción va fijada por SHA de 40 hex.
Salida: 0 PASS · 1 FAIL (motivo por línea) · 2 entrada ilegible (fail-closed).
"""
import re
import sys

try:
    import yaml
except ImportError:  # sin parser no hay veredicto
    print("FAIL: falta PyYAML", file=sys.stderr)
    sys.exit(2)

SECRET = "CONFIDENTIALITY_HMAC_KEY"
PR_EVENTS = ("pull_request", "pull_request_target")
# workflow_run hereda los secretos y suele procesar artefactos de una PR: mismo trato que un evento de PR.
SECRET_EVENTS = PR_EVENTS + ("workflow_run",)
# Formas que exponen la clave sin nombrarla (expresiones de Actions: sin distinguir mayúsculas).
# «secrets: inherit» se mira en la clave secrets de cada job, no en el texto: así un script de un
# run: que contenga esa línea no es un falso positivo (rev-1472 C-P2-2).
SECRET_BULK = re.compile(r"tojson\(\s*secrets\s*\)", re.I)
EXPR_TOKEN = re.compile(r"'(?:[^']|'')*'|\bsecrets\b", re.I)
STATIC_SECRET = re.compile(r"secrets\s*(?:\.\s*([A-Za-z_][A-Za-z0-9_]*)|"
                           r"\[\s*'([A-Za-z_][A-Za-z0-9_]*)'\s*\])", re.I)
PR_HEAD_REF = re.compile(r"github\.event\.pull_request\.head\.(sha|ref)|github\.head_ref")
# Un paso que solo trae la cabeza de la PR como datos: sin `uses`, la cabeza llega solo por
# `env` (nunca interpolada en `run`), hace `git fetch` a refs/remotes/ y compara con test/[,
# sin ninguna orden ni fichero que pase el sha o el árbol a otro paso o lo deje en el árbol.
FETCH_DATA = re.compile(r"\bgit\b[^\n;|&]*\bfetch\b[^\n;|&]*refs/remotes/")
COMPARE = re.compile(r"(?:^|[\s;&|(])(?:test|\[)\s")
FORBIDDEN_IN_DATA_STEP = re.compile(
    r"checkout|switch|reset|restore|worktree|merge|cherry-pick|read-tree|\bapply\b|archive|"
    r"stash|rebase|\bam\b|FETCH_HEAD|--source|GITHUB_(?:ENV|OUTPUT|PATH|STATE|STEP_SUMMARY)|"
    r"\bgh\b|\bcurl\b|\bwget\b|\beval\b|\bbash\b|\bsh\b\s+-c|\bsource\b|\.\s+/", re.I)
PINNED = re.compile(r"^[^@\s]+@[0-9a-f]{40}$")
DIAGNOSTICS = {
    "pr-hmac": "un workflow disparado por PR o workflow_run referencia CONFIDENTIALITY_HMAC_KEY",
    "pr-bulk": "un workflow disparado por PR o workflow_run expone todos los secretos (toJSON(secrets) o secrets: inherit)",
    "pr-dynamic": "un workflow disparado por PR o workflow_run usa un acceso no estático al contexto de secretos o a la clave de auditoría",
    "pr-head": "pull_request_target con checkout de la ref de la PR",
    "main-event": "debe dispararse solo con push a main",
    "main-permissions": "permisos de workflow distintos de contents: read",
    "job-shape": "job ilegible",
    "job-permissions": "job con permisos distintos de contents: read",
    "action-pin": "acción no fijada por SHA",
    "main-secrets": "referencia al contexto secrets o herencia de secretos",
    "jobs-missing": "sin jobs",
}


def load(path):
    with open(path, encoding="utf-8") as f:
        doc = yaml.safe_load(f.read())
    if not isinstance(doc, dict):
        raise ValueError("no es un mapa YAML")
    # PyYAML 1.1 lee la clave «on» como True.
    on = doc.get("on", doc.get(True))
    # Se busca en el YAML ya parseado y volcado: un comentario que nombra la clave no es una referencia.
    body = yaml.safe_dump(doc, allow_unicode=True, sort_keys=True, width=10**9)
    return body, doc, on


def events(on):
    if isinstance(on, str):
        return {on: None}
    if isinstance(on, list):
        return {e: None for e in on}
    if isinstance(on, dict):
        return on
    return {}


def expressions(value):
    """Yield expression bodies from YAML values; quoted '}}' never closes an expression."""
    if isinstance(value, dict):
        for child in value.values():
            yield from expressions(child)
    elif isinstance(value, list):
        for child in value:
            yield from expressions(child)
    elif isinstance(value, str):
        pos = 0
        while (start := value.find("${{", pos)) != -1:
            pos, quoted = start + 3, False
            while pos < len(value):
                if value[pos] == "'":
                    if quoted and value[pos:pos + 2] == "''":
                        pos += 2
                        continue
                    quoted = not quoted
                elif not quoted and value[pos:pos + 2] == "}}":
                    break
                pos += 1
            yield value[start + 3:pos]
            pos += 2


def dynamic_secret_access(doc):
    # Access by a computed key or the whole context can expose HMAC without naming it.
    # Quoted text is a literal, not a context reference; only static named accesses are allowed.
    for expression in expressions(doc):
        for token in EXPR_TOKEN.finditer(expression):
            if token.group().startswith("'"):
                continue
            named = STATIC_SECRET.match(expression, token.start())
            if named is None:
                return True
            if (named.group(1) or named.group(2)).upper() == SECRET:
                return True
    return False


def secret_context_used(doc):
    return any(not token.group().startswith("'")
               for expression in expressions(doc) for token in EXPR_TOKEN.finditer(expression))


def inherits_secrets(doc):
    jobs = doc.get("jobs")
    if not isinstance(jobs, dict):
        return False
    return any(isinstance(j, dict) and str(j.get("secrets", "")).strip().lower() == "inherit"
               for j in jobs.values())


def _values(node):
    if isinstance(node, dict):
        return " ".join(_values(v) for v in node.values())
    if isinstance(node, (list, tuple)):
        return " ".join(_values(v) for v in node)
    return "" if node is None else str(node)


def _data_only_step(step):
    """Paso que solo trae la cabeza de la PR como datos para comparar su sha."""
    if not isinstance(step, dict) or step.get("uses") is not None:
        return False
    run = step.get("run")
    if not isinstance(run, str) or PR_HEAD_REF.search(run):
        return False
    others = {k: v for k, v in step.items() if k not in ("run", "env", "name")}
    if others and PR_HEAD_REF.search(_values(others)):
        return False
    return bool(FETCH_DATA.search(run) and COMPARE.search(run)
                and not FORBIDDEN_IN_DATA_STEP.search(run))


def checks_out_pr_head(doc):
    """Fallo cerrado: cualquier mención de la cabeza de la PR (head.sha, head.ref, head_ref)
    en un workflow con pull_request_target es hallazgo, salvo en un paso que solo la trae como
    datos (_data_only_step). Cuenta aunque el árbol cambie en otro paso, por GITHUB_ENV,
    por GITHUB_OUTPUT o por una acción local."""
    if not isinstance(doc, dict):
        return bool(PR_HEAD_REF.search(str(doc)))
    rest = dict(doc)
    jobs = rest.get("jobs")
    if isinstance(jobs, dict):
        kept = {}
        for name, job in jobs.items():
            if isinstance(job, dict) and isinstance(job.get("steps"), list):
                job = dict(job)
                # El env de un paso de datos se descarta; cualquier otro paso conserva todo.
                job["steps"] = [{k: v for k, v in st.items() if k != "env"}
                                if _data_only_step(st) else st for st in job["steps"]]
            kept[name] = job
        rest["jobs"] = kept
    return bool(PR_HEAD_REF.search(_values(rest)))


def check_pr_secrets(path):
    text, doc, on = load(path)
    ev = events(on)
    bad = []
    if any(e in ev for e in SECRET_EVENTS):
        if SECRET.lower() in text.lower():
            bad.append("pr-hmac")
        if SECRET_BULK.search(text) or inherits_secrets(doc):
            bad.append("pr-bulk")
        if dynamic_secret_access(doc):
            bad.append("pr-dynamic")
    if "pull_request_target" in ev and checks_out_pr_head(doc):
        bad.append("pr-head")
    return bad


def check_main_audit(path):
    text, doc, on = load(path)
    bad = []
    ev = events(on)
    push = ev.get("push") if isinstance(ev, dict) else None
    if set(ev) != {"push"} or not isinstance(push, dict) or push.get("branches") != ["main"] or \
            set(push) - {"branches"}:
        bad.append("main-event")
    if doc.get("permissions") != {"contents": "read"}:
        bad.append("main-permissions")
    for job in (doc.get("jobs") or {}).values():
        if not isinstance(job, dict):
            bad.append("job-shape")
            continue
        if "permissions" in job and job["permissions"] != {"contents": "read"}:
            bad.append("job-permissions")
        for step in job.get("steps") or []:
            uses = step.get("uses") if isinstance(step, dict) else None
            if uses and not uses.startswith("./") and not PINNED.match(uses):
                bad.append("action-pin")
    if secret_context_used(doc) or SECRET_BULK.search(text) or inherits_secrets(doc):
        bad.append("main-secrets")
    if not doc.get("jobs"):
        bad.append("jobs-missing")
    return bad


def main(argv):
    if len(argv) < 2 or argv[0] not in ("pr-secrets", "main-audit") or (argv[0] == "main-audit" and len(argv) != 2):
        print(__doc__, file=sys.stderr)
        return 2
    failed = False
    for p in argv[1:]:
        try:
            findings = check_pr_secrets(p) if argv[0] == "pr-secrets" else check_main_audit(p)
        except (OSError, ValueError, yaml.YAMLError):
            # Los errores de PyYAML pueden incluir el contenido de la línea.
            # El workflow inspeccionado no debe acabar volcado en el log.
            print(f"FAIL: {p}: YAML inválido o fichero ilegible", file=sys.stderr)
            return 2
        # Only constant diagnostic messages reach the log. Workflow values and returned findings
        # select a reason but are never interpolated, even for job names or invalid action refs.
        failed = failed or bool(findings)
        for code, message in DIAGNOSTICS.items():
            if code in findings:
                print(f"FAIL: {p}: {message}")
    if failed:
        return 1
    print(f"PASS: {argv[0]} ({len(argv) - 1} workflow(s))")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
