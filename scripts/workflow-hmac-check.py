#!/usr/bin/env python3
"""workflow-hmac-check.py — SE-501 AC-6 y AC-15: chequeo estático de workflows de GitHub Actions.

Uso:
  workflow-hmac-check.py pr-secrets <workflow.yml>...   AC-15/I3: ningún workflow disparado por
      pull_request, pull_request_target o workflow_run referencia CONFIDENTIALITY_HMAC_KEY ni expone
      todos los secretos (toJSON(secrets), secrets: inherit); ninguno declara
      pull_request_target junto a un checkout de la ref de la PR (AC-6): checkout de algo que no sea
      la base, una orden git que materialice otra ref, o la cabeza nombrada fuera del env de un paso
      run:. Ese paso solo puede traerla como datos (git fetch, rev-parse, merge-base, cat-file -e|-t
      y test); un paso uses: nunca la recibe. La exención solo vale si todo el job tiene la forma
      permitida (shell bash/sh, uses: solo checkout de la base, demás órdenes en lista permitida);
      si no, la cabeza nombrada da FAIL como antes.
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
PR_HEAD_REF = re.compile(r"github\.event\.pull_request\.head\.(sha|ref|repo)|github\.head_ref")
# pull_request_target: un checkout solo puede traer la base. Cualquier otra ref o repo (la cabeza, el
# merge de refs/pull, una indirección por env/steps/inputs) es código de la PR con el token de la base.
SAFE_CHECKOUT = {
    "ref": {"${{ github.event.pull_request.base.sha }}", "${{ github.event.pull_request.base.ref }}",
            "${{ github.sha }}", "${{ github.base_ref }}"},
    "repository": {"${{ github.repository }}"},
}
# Órdenes que dejan contenido de otra ref en el árbol de trabajo. Un fetch a una ref remota y su
# rev-parse solo traen datos y no casan.
MATERIALIZE = re.compile(r"\bgit\b[^\n;&|]*?\s(checkout|switch|worktree|restore|read-tree|reset|merge|rebase|"
                         r"cherry-pick|am|apply|pull|stash|archive)\b|\bgh\s+pr\s+checkout\b")
# Un paso con la cabeza en su env solo puede traerla y contrastarla: lista permitida, no de exclusión
# (rev-son-c-nocturna-roja-r1 P1-1). Cada orden debe ser git con un verbo de solo datos, o test / [.
HEAD_ENV_COMMANDS = {"git", "test", "["}
HEAD_ENV_GIT_VERBS = {"fetch", "rev-parse", "merge-base", "cat-file"}
COMMAND_START = re.compile(r"(?:^|&&|\|\||[;\n|(`!]|(?<!\$)\{)\s*([^\s;&|()`]*)")


def join_continuations(script):
    return re.sub(r"\\\r?\n", " ", script)


def unquoted(script):
    """Une continuaciones y quita comillas y barras: «"git"», «git""» y «'g''it'» quedan como git.

    Las órdenes y los verbos se miran sobre este mismo texto (rev-son-c-nocturna-roja-r2 P1-A). Un ; o un
    # entre comillas pasa a contar como separador u orden: la lista permitida falla cerrado.
    """
    return re.sub(r"['\"\\]", "", join_continuations(script))


GIT_WORD = re.compile(r"(?:^|(?<=[\s;&|(`{!/]))git(?=\s|$)")


def git_invocations(script):
    """Argumentos de cada git del texto ya sin comillas, hasta el separador, tras -C <dir> y --no-pager."""
    for git in GIT_WORD.finditer(script):
        args = re.split(r"[;&|()`\n]", script[git.end():], maxsplit=1)[0].split()
        while args and args[0] in ("-C", "--no-pager"):
            args = args[2:] if args[0] == "-C" else args[1:]
        yield args


def git_is_data_only(args, extra=()):
    """fetch, rev-parse, merge-base y cat-file -e|-t (más los verbos de extra); cualquier otra cosa no."""
    if not args or args[0] not in HEAD_ENV_GIT_VERBS.union(extra):
        return False
    return args[0] != "cat-file" or (len(args) >= 2 and args[1] in ("-e", "-t"))


CLONE_VALUE_OPTIONS = {"-b", "--branch", "--depth", "-o", "--origin", "-c", "--config", "--reference",
                       "--filter", "-j", "--jobs", "--template", "-u", "--upload-pack", "--separate-git-dir",
                       "--shallow-since", "--shallow-exclude", "--server-option"}
# Nombres con los que otro paso del job llega a lo traído (rev-son-c-nocturna-roja-r2 P1-B).
FETCHED_REF = re.compile(r"FETCH_HEAD|refs/(?:remotes|pull)/")


def clone_is_remote(args):
    """git clone solo de una URL https:// (instalar una herramienta), nunca del repo local con lo traído."""
    rest = args[1:]
    while rest and rest[0].startswith("-"):
        rest = rest[2:] if rest[0] in CLONE_VALUE_OPTIONS else rest[1:]
    return bool(rest) and rest[0].startswith("https://")


def sibling_run_keeps_fetch_as_data(script):
    """Otro paso del job que trajo la cabeza: sin nombrar lo traído y con git solo de datos o clone https."""
    script = unquoted(script)
    if FETCHED_REF.search(script):
        return False
    for args in git_invocations(script):
        if args[:1] == ["clone"]:
            if not clone_is_remote(args):
                return False
        elif not git_is_data_only(args, extra=("ls-remote", "version")):
            return False
    return True


def head_env_run_is_data_only(script):
    """True si el run solo trae la cabeza como datos: git fetch/rev-parse/merge-base/cat-file -e|-t y test."""
    script = unquoted(script)
    for start in COMMAND_START.finditer(script):
        word = start.group(1)
        if word == "" or word == "]":
            continue
        if word not in HEAD_ENV_COMMANDS:
            return False
    return all(git_is_data_only(args) for args in git_invocations(script))


# rev-son-c-nocturna-roja-r3: la exención del env solo vale para un job de forma permitida. Cada ronda
# anterior cerró sondas con listas de exclusión sobre run:, y uses:, shell: o defaults quedaban exentos.
# Ahora todo lo que no está en estas listas devuelve el veredicto de main (la cabeza nombrada => FAIL).
EXEMPT_STEP_KEYS = {"name", "id", "if", "env", "run", "uses", "with", "shell", "working-directory",
                    "timeout-minutes", "continue-on-error"}
EXEMPT_SHELLS = {"bash", "sh"}
SIBLING_COMMANDS = {"git", "test", "[", "bats"}


def https_clone_destinations(scripts):
    """Directorios absolutos donde el job clona una herramienta por https:// (p. ej. /tmp/bats)."""
    dests = set()
    for script in scripts:
        for args in git_invocations(unquoted(script)):
            if args[:1] != ["clone"] or not clone_is_remote(args):
                continue
            rest = args[1:]
            while rest and rest[0].startswith("-"):
                rest = rest[2:] if rest[0] in CLONE_VALUE_OPTIONS else rest[1:]
            if len(rest) >= 2 and rest[1].startswith("/") and ".." not in rest[1]:
                dests.add(rest[1].rstrip("/") + "/")
    return dests


def sibling_commands_allowed(script, dests):
    """Cada orden de otro paso: git, test, [, bats o un fichero de una herramienta clonada; sudo delante vale."""
    script = unquoted(script)
    for start in COMMAND_START.finditer(script):
        words = re.split(r"[;&|()`\n]", script[start.start(1):], maxsplit=1)[0].split()
        if words[:1] == ["sudo"]:
            words = words[1:]
            if not words or words[0].startswith("-"):
                return False
        word = words[0] if words else ""
        if word in ("", "]") or word in SIBLING_COMMANDS:
            continue
        if ".." in word or not any(word.startswith(d) for d in dests):
            return False
    return True


def job_shape_is_exempt(doc, job, steps, head):
    """True si el job que trae la cabeza tiene la forma permitida; si no, rige el veredicto de main."""
    for owner in (doc, job):
        defaults = owner.get("defaults") or {}
        run_defaults = defaults.get("run") or {} if isinstance(defaults, dict) else None
        if not isinstance(run_defaults, dict):
            return False
        if "shell" in run_defaults and str(run_defaults["shell"]).strip() not in EXEMPT_SHELLS:
            return False
    runs = [str(s.get("run", "")) for s in steps]
    dests = https_clone_destinations(runs)
    for step, has_head, run in zip(steps, head, runs):
        if not set(step) <= EXEMPT_STEP_KEYS:
            return False
        if "shell" in step and str(step["shell"]).strip() not in EXEMPT_SHELLS:
            return False
        if "uses" in step:
            if not str(step["uses"]).lower().startswith("actions/checkout@") or "run" in step:
                return False
        elif not has_head and not (sibling_run_keeps_fetch_as_data(run) and sibling_commands_allowed(run, dests)):
            return False
    return True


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


def steps_of(doc):
    for job in (doc.get("jobs") or {}).values() if isinstance(doc.get("jobs"), dict) else ():
        if isinstance(job, dict) and isinstance(job.get("steps"), list):
            yield from (s for s in job["steps"] if isinstance(s, dict))


def checks_out_pr_head(doc):
    """AC-6: pull_request_target sin ejecutar ni dejar en el árbol el código de la PR.

    Se permite nombrar la cabeza solo en el env de un paso (p. ej. contrastar head.sha con lo traído
    como datos, SE-498); en cualquier otro sitio del workflow cuenta como uso de la cabeza.
    """
    for job in (doc.get("jobs") or {}).values() if isinstance(doc.get("jobs"), dict) else ():
        steps = [s for s in job.get("steps") or [] if isinstance(s, dict)] if isinstance(job, dict) else []
        if not isinstance(job, dict) or not isinstance(job.get("steps"), list):
            continue
        head = [PR_HEAD_REF.search(yaml.safe_dump(s.get("env"), allow_unicode=True, width=10**9)) is not None
                for s in steps]
        # La exención del env es por paso, pero el árbol es del job: solo un job de forma permitida la tiene.
        if any(head) and not job_shape_is_exempt(doc, job, steps, head):
            return True
    for step in steps_of(doc):
        uses = str(step.get("uses", ""))
        # GitHub resuelve owner/repo sin distinguir mayúsculas (rev-son-c-nocturna-roja-r2 P2-A).
        if uses.lower().startswith("actions/checkout@"):
            with_ = step.get("with") or {}
            if not isinstance(with_, dict):
                return True
            for key, safe in SAFE_CHECKOUT.items():
                if key in with_ and str(with_[key]).strip() not in safe:
                    return True
        run = str(step.get("run", ""))
        if MATERIALIZE.search(join_continuations(run)):
            return True
        if PR_HEAD_REF.search(yaml.safe_dump(step.get("env"), allow_unicode=True, width=10**9)):
            # La cabeza en el env de un paso uses: la recibe código de terceros.
            if "uses" in step or not head_env_run_is_data_only(run):
                return True
    stripped = {k: v for k, v in doc.items() if k != "jobs"}
    jobs = {}
    for name, job in (doc.get("jobs") or {}).items() if isinstance(doc.get("jobs"), dict) else ():
        if isinstance(job, dict) and isinstance(job.get("steps"), list):
            job = dict(job, steps=[{k: v for k, v in s.items() if k != "env"} if isinstance(s, dict) else s
                                   for s in job["steps"]])
        jobs[name] = job
    stripped["jobs"] = jobs
    return bool(PR_HEAD_REF.search(yaml.safe_dump(stripped, allow_unicode=True, width=10**9)))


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
