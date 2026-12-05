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
# Cabeza de la PR: se compara la cadena de acceso al contexto github ya normalizada (ver
# context_chains), no el texto: GitHub acepta puntos, índices con comillas, espacios y mayúsculas.
PR_HEAD_PATHS = (("event", "pull_request", "head", "sha"), ("event", "pull_request", "head", "ref"),
                 ("head_ref",))
_DYN = None  # segmento no calculable en estático (índice computado o «*»): casa con cualquier clave
_GITHUB = re.compile(r"(?<![\w.@/-])github(?![\w-])", re.I)
_IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_-]*")
# Lista blanca de forma completa (r2 P1-1). El único paso que puede nombrar la cabeza de la PR es
# uno cuyo `run` casa ENTERO (fullmatch) con: git [-C ruta] fetch [--no-tags] origin
# "+refs/pull/${NUM}/head:refs/remotes/X" && test "$(git [-C ruta] rev-parse refs/remotes/X)" = "$SHA".
# El `-C ruta` de rev-parse es idéntico letra a letra al de fetch (o ambos faltan): una sola orden
# no puede comprobar un repositorio distinto del que descargó. Sin `|`, `>`, `;`, saltos de línea
# ni ninguna otra orden: todo lo demás falla.
_PATH = r"[A-Za-z0-9_][A-Za-z0-9_./-]*"
# Nombres de variable en lista cerrada (nunca BASH_ENV, GIT_*, PATH...). El número de la PR puede ir
# como literal o por env; el sha siempre por env.
_NUMVAR = r"(?:PR_NUMBER|PR_NUM|PR_ID|NUMBER)"
_SHAVAR = r"(?:H|SHA|HEAD|HEAD_SHA|PR_SHA|PR_HEAD_SHA)"
_REF = r"[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*"
DATA_RUN = re.compile(
    rf'git(?P<c> -C {_PATH})? fetch(?: --no-tags)? origin '
    rf'"\+refs/pull/(?:[0-9]{{1,9}}|\$\{{(?P<num>{_NUMVAR})\}})/head:refs/remotes/(?P<ref>{_REF})" && '
    rf'test "\$\(git(?(c)(?P=c)) rev-parse refs/remotes/(?P=ref)\)" = "\$(?P<sha>{_SHAVAR})"')
EXPR_WHOLE = re.compile(r"\s*\$\{\{(.*)\}\}\s*", re.S)
CTX_NUM = ("event", "pull_request", "number")
CTX_SHA = ("event", "pull_request", "head", "sha")
CTX_BASE_SHA = ("event", "pull_request", "base", "sha")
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


def _skip_ws(t, i):
    while i < len(t) and t[i].isspace():
        i += 1
    return i


def _chain(t, i):
    """Lee desde t[i] (justo tras «github») la cadena de accesos y devuelve (segmentos, fin).
    Segmento = clave en minúsculas (los contextos no distinguen mayúsculas) o _DYN. Puntos e
    índices con comillas simples o dobles, con espacios, son la misma cadena."""
    segs = []
    while True:
        j = _skip_ws(t, i)
        if j < len(t) and t[j] == ".":
            j = _skip_ws(t, j + 1)
            if j < len(t) and t[j] == "*":
                segs.append(_DYN)
                i = j + 1
                continue
            m = _IDENT.match(t, j)
            if not m:
                return segs, i
            segs.append(m.group().lower())
            i = m.end()
        elif j < len(t) and t[j] == "[":
            k = _skip_ws(t, j + 1)
            if k < len(t) and t[k] in "'\"":
                q, e = t[k], k + 1
                while e < len(t):
                    if t[e] == q:
                        if q == "'" and t[e:e + 2] == "''":
                            e += 2
                            continue
                        break
                    e += 1
                end = _skip_ws(t, e + 1)
                if e < len(t) and end < len(t) and t[end] == "]":
                    segs.append(t[k + 1:e].replace("''", "'").lower())
                    i = end + 1
                    continue
            # Índice calculado o ilegible: se salta hasta su «]» y casa con cualquier clave.
            depth, e, quoted = 1, j + 1, None
            while e < len(t) and depth:
                c = t[e]
                if quoted:
                    quoted = None if c == quoted else quoted
                elif c in "'\"":
                    quoted = c
                elif c == "[":
                    depth += 1
                elif c == "]":
                    depth -= 1
                e += 1
            segs.append(_DYN)
            i = e
            if depth:  # sin cierre: nada más que leer
                return segs, i
        else:
            return segs, i


def context_chains(text):
    """(segmentos, tras_github) de cada acceso al contexto github que aparece en el texto."""
    for m in _GITHUB.finditer(text):
        segs, _ = _chain(text, m.end())
        yield segs


def _covers(segs, path):
    # Casa si coinciden los segmentos comunes: un acceso más corto (github, github.event...) o
    # con índice calculado puede llegar a la cabeza, así que cuenta. Fallo cerrado.
    return all(a is _DYN or a == b for a, b in zip(segs, path))


def names_pr_head(text, allow_bare_context=False):
    return any((segs or allow_bare_context) and any(_covers(segs, p) for p in PR_HEAD_PATHS)
               for segs in context_chains(text))


def _exact_expr(value, path):
    """La cadena es exactamente `${{ github<acceso> }}` y su forma canónica es path."""
    m = EXPR_WHOLE.fullmatch(str(value))
    if not m:
        return False
    body = m.group(1).strip()
    g = _GITHUB.match(body)
    if not g or g.start() != 0:
        return False
    segs, end = _chain(body, g.end())
    return _skip_ws(body, end) == len(body) and tuple(segs) == path


def _data_only_step(step):
    """Paso que solo trae la cabeza de la PR como datos para comparar su sha: claves exactas
    (name, env, run), env exactamente {número, sha} con sus expresiones y run con la forma
    completa de DATA_RUN. Cualquier otra cosa no es un paso de datos."""
    if not isinstance(step, dict) or not set(step) <= {"name", "env", "run"}:
        return False
    run, env = step.get("run"), step.get("env")
    if not isinstance(run, str) or not isinstance(env, dict):
        return False
    m = DATA_RUN.fullmatch(run[:-1] if run.endswith("\n") else run)
    if not m or set(env) != {v for v in (m["num"], m["sha"]) if v}:
        return False
    return bool(_exact_expr(env[m["sha"]], CTX_SHA)
                and (not m["num"] or _exact_expr(env[m["num"]], CTX_NUM)))


CONSUMER_RUN = re.compile(r"bats base/tests/[A-Za-z0-9_][A-Za-z0-9_.-]*\.bats\n?")
# Claves de entorno permitidas al consumidor y su único valor (la ref solo en CONTROL_EPOCH_HEAD).
CONSUMER_ENV = {
    "CONTROL_EPOCH_HEAD": None,  # None = "refs/remotes/<ref>"
    "CONTROL_EPOCH_REPO": "${{ github.workspace }}/base",
    "CONTROL_EPOCH_BASE": "${{ github.event.pull_request.base.sha }}",
}
# Única otra forma de paso permitida tras un paso de datos: instalar bats fijado por sha.
SAFE_RUN_LINES = (
    re.compile(r"git clone --depth 1 --branch v[0-9.]+ https://github\.com/bats-core/bats-core\.git /tmp/bats"),
    re.compile(r'test "\$\(git -C /tmp/bats rev-parse HEAD\)" = [0-9a-f]{40}'),
    re.compile(r"sudo /tmp/bats/install\.sh /usr/local"),
)


def _safe_step(step):
    if not isinstance(step, dict) or not set(step) <= {"name", "run"}:
        return False
    run = step.get("run")
    if not isinstance(run, str):
        return False
    lines = [ln.strip() for ln in run.splitlines() if ln.strip()]
    # Secuencia exacta clone, test del sha, install: sin la comprobación (o con otro orden) el tag
    # mutable v[0-9.]+ instalaría código no fijado.
    return len(lines) == len(SAFE_RUN_LINES) and all(
        p.fullmatch(ln) for p, ln in zip(SAFE_RUN_LINES, lines))


def _data_ref(step):
    """Nombre de la ref que descarga un paso de datos (p. ej. pr/head), o None."""
    if not _data_only_step(step):
        return None
    run = step["run"]
    return DATA_RUN.fullmatch(run[:-1] if run.endswith("\n") else run)["ref"]


def _consumer_step(step, ref):
    """Único consumo permitido de la ref descargada: un paso que ejecuta un test bats de la
    base y recibe la ref solo como valor exacto de variables de entorno (claves name, env, run).
    Cualquier otro uso (checkout, switch, archive, una acción, un guion) podría ejecutar código
    de la PR con el contexto elevado de pull_request_target."""
    if not isinstance(step, dict) or not set(step) <= {"name", "env", "run"}:
        return False
    env, run = step.get("env"), step.get("run")
    if not isinstance(env, dict) or not isinstance(run, str) or not CONSUMER_RUN.fullmatch(run):
        return False
    return all(k in CONSUMER_ENV and str(v) == (CONSUMER_ENV[k] or "refs/remotes/" + ref)
               for k, v in env.items())


CHECKOUT_USES = re.compile(r"actions/checkout@[0-9a-f]{40}")


def _base_checkout_step(step):
    """Único paso previo al de datos: actions/checkout fijado por sha, de la base del evento, en
    base/, sin credenciales (claves name/uses/with; with exactamente ref, path, fetch-depth,
    persist-credentials)."""
    if not isinstance(step, dict) or not set(step) <= {"name", "uses", "with"}:
        return False
    uses, w = step.get("uses"), step.get("with")
    if not isinstance(uses, str) or not CHECKOUT_USES.fullmatch(uses) or not isinstance(w, dict):
        return False
    depth = w.get("fetch-depth")
    return (set(w) == {"ref", "path", "fetch-depth", "persist-credentials"}
            and _exact_expr(w["ref"], CTX_BASE_SHA) and w["path"] == "base"
            and w["persist-credentials"] is False
            and isinstance(depth, int) and not isinstance(depth, bool))


# Claves permitidas en un job con paso de datos y en el nivel superior del workflow. Todo lo que
# alimenta el entorno o el intérprete de un paso (env, defaults, container, services, strategy…)
# queda fuera: GitHub lo fusiona en cada paso (BASH_ENV, shell) y ejecutaría código de la PR.
JOB_KEYS_OK = {"name", "runs-on", "timeout-minutes", "steps", "permissions", "if"}
TOP_KEYS_OK = {"name", "on", True, "permissions", "jobs", "concurrency"}  # `on` carga como True


def consumes_downloaded_ref(doc):
    """Un paso que no es de datos menciona la ref descargada por un paso de datos y no es el
    consumidor permitido: hallazgo."""
    for job in (doc.get("jobs") or {}).values() if isinstance(doc, dict) else ():
        steps = job.get("steps") if isinstance(job, dict) else None
        if not isinstance(steps, list):
            continue
        refs = {r for r in map(_data_ref, steps) if r}
        if not refs:
            continue
        if not set(job) <= JOB_KEYS_OK or not set(doc) <= TOP_KEYS_OK:
            return True
        # Lista de permitidos (no de prohibidos): tras el primer paso de datos solo valen otro
        # paso de datos, el consumidor fijo o la instalación de bats. FETCH_HEAD, for-each-ref,
        # comillas partidas, etc. llegan a la cabeza sin nombrar la ref y no se pueden listar.
        first = next(i for i, st in enumerate(steps) if _data_ref(st))
        # Los pasos previos también alimentan el entorno (GITHUB_ENV), el PATH (GITHUB_PATH) y el
        # árbol del consumidor: solo vale el checkout de la base fijado por sha.
        if not all(_base_checkout_step(st) for st in steps[:first]):
            return True
        for st in steps[first + 1:]:
            if _data_ref(st) or _safe_step(st) or any(_consumer_step(st, r) for r in refs):
                continue
            return True
    return False


def _mentions_head(node):
    # Texto completo (cubre `if:` sin llaves) y cuerpos de ${{ }} (donde «github» a secas, p. ej.
    # toJSON(github), también llega a la cabeza). Fallo cerrado.
    return names_pr_head(_values(node)) or any(names_pr_head(e, True) for e in expressions(node))


def checks_out_pr_head(doc):
    """Fallo cerrado: cualquier mención de la cabeza de la PR (head.sha, head.ref, head_ref)
    en un workflow con pull_request_target es hallazgo, salvo en un paso que solo la trae como
    datos (_data_only_step). Cuenta aunque el árbol cambie en otro paso, por GITHUB_ENV,
    por GITHUB_OUTPUT o por una acción local."""
    if not isinstance(doc, dict):
        return _mentions_head(doc)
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
    return _mentions_head(rest) or consumes_downloaded_ref(doc)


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
