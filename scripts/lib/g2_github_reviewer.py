#!/usr/bin/env python3
"""g2_github_reviewer.py — G2 de pre-tribunal-gates.sh: la revisora la avala GitHub.

Uso: g2_github_reviewer.py HANDLE REPO_DIR NONCE

La autoridad de la revisora no sale de un fichero local (el agente corre con el mismo
UID y lo puede escribir): sale del permiso que GitHub da a ese handle sobre este
repositorio. HANDLE es lo que dice ~/.savia/preferences.yaml (autonomous_reviewer).

Acepta solo si, en este orden:
  1. HANDLE es no vacío y está dentro de [A-Za-z0-9-] (sin guion inicial). Nada más
     se interpola jamás en una orden: gh se lanza con una lista de argumentos, sin shell.
  2. No es una cuenta bot (sufijo [bot] o user.type == Bot).
  3. No es la identidad declarada del agente (SAVIA_AGENT_IDENTITY, lista separada por
     comas o espacios). Esa se rechaza siempre.
  4. owner/repo salen del remoto `origin` de REPO_DIR (https o ssh de github.com).
  5. gh está instalado y autenticado (`gh api user`).
  6. `gh api repos/<owner>/<repo>/collaborators/<handle>/permission` devuelve
     permission write, maintain o admin.
  7. Si coincide con la identidad con la que el agente firma o empuja (la cuenta de gh,
     o el login del correo noreply de git), solo pasa siendo la operadora única: la
     única persona (type User) con permiso de escritura del repositorio. Así una
     operadora que es a la vez autora y revisora (Regla 8) no queda bloqueada, pero una
     cuenta aparte del agente con write sí.

Al aceptar imprime, como última línea, `G2_OK nonce=<NONCE> login=<login de GitHub>
permission=<permiso>`. La puerta genera el NONCE aleatorio y solo cree al validador si
esa línea aparece con su nonce y el login esperado: un rc 0 sin ella es un rechazo (un
sustituto que sale con 0 sin ejecutar nada no prueba nada). git y gh se llaman por ruta
absoluta fija (/usr/bin, /usr/local/bin), nunca por PATH ni por variables del entorno.

Criterio: G2 no acepta del entorno nada que cambie qué se ejecuta o qué se cree. No hay modo
de prueba en este fichero: ninguna variable del entorno elige git, gh ni el intérprete. Los
tests reescriben TOOL_DIRS y ANCHOR_REPOS en una copia. git y gh corren con un entorno
construido desde cero (PATH fijo, HOME real de la cuenta, LANG; git con config global y de
sistema anuladas). Si el llamante fija G2_*, GIT_* con efecto, GH_TOKEN/GITHUB_TOKEN/GH_HOST,
un GH_CONFIG_DIR no estándar, o su config global de git reescribe origin, G2 lo dice y
bloquea. El owner/repo debe coincidir con ANCHOR_REPOS (constante versionada).

Falla cerrado: sin red, sin gh, sin autenticación, con 404, con una respuesta que no se
entiende o con una lista de colaboradores truncada. Sin caché. Salida: una línea con el
motivo en stdout; sale 0 si acepta y 1 si no.

Límite: un proceso con el mismo usuario puede modificar cualquier comprobación local (este
fichero, la puerta, el remoto origin, ~/.savia), también el agente dentro de Claude Code: puede
editar una copia y ejecutarla. Esto es una comprobación de coherencia, no contención. La
autoridad real es el permiso de GitHub más el grant de la operadora; la solución de fondo es
la credencial separada de SE-488 (ver docs/migracion-revisora-fuera-workspace.md).
"""
import json
import os
import pwd
import re
import subprocess
import sys

HANDLE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9-]{0,38}$")
WRITE_PERMS = {"write", "maintain", "admin"}
GH_TIMEOUT = 20
PER_PAGE = 100
REMOTE_RE = re.compile(
    r"^(?:https://(?:[^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com/)"
    r"([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(?:\.git)?/?$"
)
NONCE_RE = re.compile(r"^[0-9a-f]{16,64}$")
TOOL_DIRS = ("/usr/bin", "/usr/local/bin")
# Repositorio ancla (HOLD #1796 r4): el único sobre el que G2 pregunta a GitHub. El remoto
# origin leído con el entorno limpio tiene que coincidir; si no, falla cerrado. Constante
# versionada: cambiarla es un cambio de código revisado, no de entorno. Admite el nombre
# actual y el histórico del mismo repositorio.
ANCHOR_REPOS = ("gonzalezpazmonica/pm-workspace", "gonzalezpazmonica/savia")
# Variables del llamante que cambian qué repositorio, qué cuenta o qué binario ve G2. Si
# aparece alguna, G2 no sigue: lo dice y bloquea (además de no pasárselas a git ni a gh).
GIT_BENIGN = {"GIT_EDITOR", "GIT_PAGER", "GIT_SEQUENCE_EDITOR", "GIT_TERMINAL_PROMPT",
              "GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_AUTHOR_DATE",
              "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "GIT_COMMITTER_DATE"}
# Solo desactivan config (no añaden autoridad): vale GIT_CONFIG_GLOBAL/SYSTEM=/dev/null y NOSYSTEM=1.
GIT_NULL_OK = {"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"}
GH_FORBIDDEN = ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN",
                "GH_HOST", "GH_REPO", "GH_PATH", "GH_BROWSER", "GH_EXEC_PATH")
NOREPLY_RE = re.compile(r"^(?:[0-9]+\+)?([A-Za-z0-9-]+)@users\.noreply\.github\.com$", re.I)


def block(msg):
    print("G2 rechaza la revisora: " + msg)
    sys.exit(1)


def ok(msg):
    print(msg)
    print("G2_OK nonce=%s login=%s permission=%s" % (VERDICT["nonce"], VERDICT["login"], VERDICT["perm"]))
    sys.exit(0)


VERDICT = {"nonce": "", "login": "", "perm": ""}


def tool(name):
    """Ruta absoluta de un ayudante: solo TOOL_DIRS; jamás PATH ni variables del entorno."""
    for d in TOOL_DIRS:
        c = os.path.join(d, name)
        if os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return None


def real_home():
    """HOME de la cuenta (base de datos de usuarios), no el HOME del entorno del llamante."""
    try:
        return pwd.getpwuid(os.getuid()).pw_dir
    except KeyError:
        return ""


def clean_env(git=False, home=None):
    """Entorno construido desde cero para git y gh: nada del llamante pasa salvo LANG/LC_ALL."""
    env = {"PATH": "/usr/bin:/bin", "HOME": home if home is not None else real_home()}
    for k in ("LC_ALL", "LANG"):
        if os.environ.get(k):
            env[k] = os.environ[k]
    if git:
        env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL="/dev/null", GIT_TERMINAL_PROMPT="0")
    else:
        env.update(GH_PROMPT_DISABLED="1", NO_COLOR="1")
    return env


def tampered_env():
    """Nombres de las variables del llamante que intentan elegir repositorio, cuenta o binario; None si limpio."""
    names = [k for k in os.environ
             if k.startswith("G2_") or (k.startswith("GIT_") and k not in GIT_BENIGN
                                        and not (k in GIT_NULL_OK and os.environ[k] == GIT_NULL_OK[k]))
             or k in GH_FORBIDDEN]
    cfg = os.environ.get("GH_CONFIG_DIR")
    if cfg is not None and os.path.realpath(cfg) != os.path.realpath(os.path.join(real_home(), ".config", "gh")):
        names.append("GH_CONFIG_DIR")
    if names:
        return ", ".join(sorted({re.sub(r"[^A-Za-z0-9_]", "?", n) for n in names}))
    return None


def run(argv, cwd=None, git=False):
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=GH_TIMEOUT, cwd=cwd,
                              stdin=subprocess.DEVNULL, env=clean_env(git=git))
    except (OSError, subprocess.SubprocessError):
        return None


def origin_repo(repo_dir):
    """(owner, repo) del remoto origin leído a pelo (config local, sin insteadOf) con entorno limpio.
    Falla cerrado si la config global del llamante reescribe esa URL o si no coincide con el ancla."""
    git = tool("git")
    if not git:
        block("git no está en una ruta absoluta (/usr/bin, /usr/local/bin); no se puede leer el remoto origin.")
    r = run([git, "-C", repo_dir, "config", "--local", "--get", "remote.origin.url"], git=True)
    raw = r.stdout.strip() if r is not None and r.returncode == 0 else ""
    m = REMOTE_RE.match(raw)
    if not m:
        block("no hay remoto origin de GitHub del que sacar owner/repo; sin él no se puede preguntar a GitHub.")
    # La config global del llamante (su HOME y el real) no puede reescribir ese origin (url.<x>.insteadOf).
    for h in sorted({x for x in (os.environ.get("HOME", ""), real_home()) if x}):
        e = clean_env(git=True, home=h)
        del e["GIT_CONFIG_GLOBAL"]
        try:
            w = subprocess.run([git, "-C", repo_dir, "remote", "get-url", "origin"], capture_output=True,
                               text=True, timeout=GH_TIMEOUT, stdin=subprocess.DEVNULL, env=e)
        except (OSError, subprocess.SubprocessError):
            block("no se pudo comprobar que la configuración global de git no reescribe el remoto origin.")
        if w.returncode != 0 or w.stdout.strip() != raw:
            block("entorno manipulado: la configuración global de git (url.<x>.insteadOf) reescribe el remoto origin; G2 no sigue.")
    owner, repo = m.group(1), m.group(2)
    if ("%s/%s" % (owner, repo)).lower() not in ANCHOR_REPOS:
        block("el remoto origin (%s/%s) no es el repositorio ancla de G2; no se pregunta a GitHub por otro repositorio."
              % (re.sub(r"[^A-Za-z0-9_.-]", "?", owner), re.sub(r"[^A-Za-z0-9_.-]", "?", repo)))
    return owner, repo


def gh_api(gh, path):
    """GET por gh api. Devuelve (json, motivo): json None si falla; motivo distingue 404 de otros fallos."""
    try:
        r = subprocess.run([gh, "api", path], capture_output=True, text=True, timeout=GH_TIMEOUT,
                           stdin=subprocess.DEVNULL, env=clean_env())
    except (OSError, subprocess.SubprocessError):
        return None, "error"
    if r.returncode != 0:
        blob = (r.stdout + r.stderr).lower()
        if "404" in blob or "not found" in blob:
            return None, "404"
        if "auth" in blob or "401" in blob or "login" in blob:
            return None, "auth"
        return None, "error"
    try:
        return json.loads(r.stdout), ""
    except ValueError:
        return None, "error"


def agent_identities(repo_dir):
    """(declaradas, implícitas): quién es el agente según SAVIA_AGENT_IDENTITY y según su git."""
    declared = {
        x.lower().lstrip("@")
        for x in re.split(r"[,\s]+", os.environ.get("SAVIA_AGENT_IDENTITY", ""))
        if x
    }
    implied = set()
    git = tool("git")
    r = run([git, "-C", repo_dir, "config", "--local", "user.email"], git=True) if git else None
    if r is not None and r.returncode == 0:
        m = NOREPLY_RE.match(r.stdout.strip())
        if m:
            implied.add(m.group(1).lower())
    return declared, implied


def main():
    raw = sys.argv[1] if len(sys.argv) > 1 else ""
    repo_dir = sys.argv[2] if len(sys.argv) > 2 else "."
    nonce = sys.argv[3] if len(sys.argv) > 3 else ""
    handle = raw.strip().strip("\"'")
    if handle.startswith("@"):
        handle = handle[1:]

    bad = tampered_env()
    if bad:
        block("entorno manipulado: el llamante fija %s, que cambia qué repositorio, cuenta o binario ve G2. "
              "G2 no acepta nada del entorno; quita esas variables y repite." % bad)
    if not NONCE_RE.match(nonce):
        block("falta el nonce de la puerta (3.er argumento, 16-64 hex); sin él no hay veredicto verificable.")
    # 1-2. El handle, antes de tocar nada.
    if not handle:
        block("el handle de la revisora está vacío; ponlo en ~/.savia/preferences.yaml (autonomous_reviewer).")
    if handle.lower().endswith("[bot]"):
        block("es una cuenta bot (sufijo [bot]); la revisora tiene que ser una persona.")
    if not HANDLE_RE.match(handle):
        block("el handle tiene caracteres fuera de [A-Za-z0-9-] (o empieza por guion); no se consulta nada.")
    low = handle.lower()

    # 3. Identidad declarada del agente: siempre fuera.
    declared, implied = agent_identities(repo_dir)
    if low in declared:
        block("%s es la identidad declarada del agente (SAVIA_AGENT_IDENTITY); el agente no se revisa a sí mismo." % handle)

    # 4. owner/repo del remoto origin.
    owner, repo = origin_repo(repo_dir)

    # 5. gh instalado y autenticado.
    gh = tool("gh")
    if not gh:
        block("gh (GitHub CLI) no está instalado en una ruta absoluta (/usr/bin, /usr/local/bin); sin él no se puede validar el permiso en GitHub.")
    me, why = gh_api(gh, "user")
    if not isinstance(me, dict) or not isinstance(me.get("login"), str):
        if why == "auth":
            block("gh no está autenticado contra GitHub; ejecuta `gh auth login` y repite.")
        block("no se pudo consultar GitHub (`gh api user` falló: sin red o sin autenticación).")
    push_login = me["login"].lower()

    # 6. Permiso de la revisora en este repositorio.
    resp, why = gh_api(gh, "repos/%s/%s/collaborators/%s/permission" % (owner, repo, handle))
    if resp is None:
        if why == "404":
            block("GitHub responde 404: %s no es colaboradora de %s/%s." % (handle, owner, repo))
        block("no se pudo consultar el permiso de %s en GitHub (sin red, sin autenticación o sin acceso al repositorio)." % handle)
    if not isinstance(resp, dict):
        block("respuesta de GitHub ilegible para el permiso de %s." % handle)
    user = resp.get("user")
    if not isinstance(user, dict) or not isinstance(user.get("login"), str) or not user["login"] \
            or not isinstance(user.get("type"), str) or not user["type"]:
        block("la respuesta de GitHub para %s no trae user.login y user.type como texto; esquema incompleto." % handle)
    if user["type"].lower() == "bot" or user["login"].lower().endswith("[bot]"):
        block("%s es una cuenta bot en GitHub; la revisora tiene que ser una persona." % handle)
    if user["type"].lower() != "user":
        block("GitHub da a %s un tipo de cuenta inesperado; hace falta type User." % handle)
    if user["login"].lower() != low:
        block("GitHub contesta por otra cuenta (%s) y no por %s." % (re.sub(r"[^A-Za-z0-9-]", "?", user["login"]), handle))
    perm = resp.get("permission")
    if not isinstance(perm, str) or perm not in WRITE_PERMS:
        shown = perm if isinstance(perm, str) and re.fullmatch(r"[a-z]{1,16}", perm) else "desconocido"
        block("%s tiene permiso %s en %s/%s; hace falta write, maintain o admin." % (handle, shown, owner, repo))

    VERDICT.update(nonce=nonce, login=user["login"], perm=perm)

    # 7. Identidad con la que el agente firma o empuja: solo la operadora única.
    implied.add(push_login)
    if low in implied:
        colab, why = gh_api(gh, "repos/%s/%s/collaborators?per_page=%d" % (owner, repo, PER_PAGE))
        sole = False
        if isinstance(colab, list) and len(colab) < PER_PAGE:
            humans = []
            for c in colab:
                if not isinstance(c, dict) or str(c.get("type", "")).lower() != "user":
                    continue
                p = c.get("permissions") if isinstance(c.get("permissions"), dict) else {}
                if p.get("admin") or p.get("maintain") or p.get("push"):
                    humans.append(str(c.get("login", "")).lower())
            sole = humans == [low]
        if not sole:
            block("%s es la identidad con la que el agente firma o empuja y no es la operadora única de %s/%s "
                  "(hay otras personas con escritura o no se pudo comprobar); una cuenta del agente no se revisa a sí misma."
                  % (handle, owner, repo))
        ok("revisora %s validada en GitHub (permiso %s); operadora única, autora y revisora a la vez." % (handle, perm))
    ok("revisora %s validada en GitHub (permiso %s en %s/%s)." % (handle, perm, owner, repo))


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as exc:  # fail-closed ante cualquier fallo inesperado
        print("G2 rechaza la revisora: fallo inesperado del validador (%s)" % type(exc).__name__)
        sys.exit(1)
