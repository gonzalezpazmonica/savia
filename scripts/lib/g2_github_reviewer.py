#!/usr/bin/env python3
"""g2_github_reviewer.py — G2 de pre-tribunal-gates.sh: la revisora la avala GitHub.

Uso: g2_github_reviewer.py HANDLE REPO_DIR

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

Falla cerrado: sin red, sin gh, sin autenticación, con 404, con una respuesta que no se
entiende o con una lista de colaboradores truncada. Sin caché. Salida: una línea con el
motivo en stdout; sale 0 si acepta y 1 si no.

Límite: owner/repo y el PATH vienen del entorno del agente; es una comprobación de
coherencia, no contención (ver docs/migracion-revisora-fuera-workspace.md).
"""
import json
import os
import re
import shutil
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
NOREPLY_RE = re.compile(r"^(?:[0-9]+\+)?([A-Za-z0-9-]+)@users\.noreply\.github\.com$", re.I)


def block(msg):
    print("G2 rechaza la revisora: " + msg)
    sys.exit(1)


def ok(msg):
    print(msg)
    sys.exit(0)


def run(argv, cwd=None):
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=GH_TIMEOUT, cwd=cwd, stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return None


def gh_api(gh, path):
    """GET por gh api. Devuelve (json, motivo): json None si falla; motivo distingue 404 de otros fallos."""
    env = dict(os.environ, GH_PROMPT_DISABLED="1", NO_COLOR="1")
    try:
        r = subprocess.run([gh, "api", path], capture_output=True, text=True, timeout=GH_TIMEOUT,
                           stdin=subprocess.DEVNULL, env=env)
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
    r = run(["git", "-C", repo_dir, "config", "user.email"])
    if r is not None and r.returncode == 0:
        m = NOREPLY_RE.match(r.stdout.strip())
        if m:
            implied.add(m.group(1).lower())
    return declared, implied


def main():
    raw = sys.argv[1] if len(sys.argv) > 1 else ""
    repo_dir = sys.argv[2] if len(sys.argv) > 2 else "."
    handle = raw.strip().strip("\"'")
    if handle.startswith("@"):
        handle = handle[1:]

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
    r = run(["git", "-C", repo_dir, "remote", "get-url", "origin"])
    m = REMOTE_RE.match(r.stdout.strip()) if r is not None and r.returncode == 0 else None
    if not m:
        block("no hay remoto origin de GitHub del que sacar owner/repo; sin él no se puede preguntar a GitHub.")
    owner, repo = m.group(1), m.group(2)

    # 5. gh instalado y autenticado.
    gh = shutil.which("gh")
    if not gh:
        block("gh (GitHub CLI) no está instalado o no está en PATH; sin él no se puede validar el permiso en GitHub.")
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
    user = resp.get("user") if isinstance(resp.get("user"), dict) else {}
    if str(user.get("type", "")).lower() == "bot" or str(user.get("login", "")).lower().endswith("[bot]"):
        block("%s es una cuenta bot en GitHub; la revisora tiene que ser una persona." % handle)
    if user.get("login") and str(user["login"]).lower() != low:
        block("GitHub contesta por otra cuenta (%s) y no por %s." % (re.sub(r"[^A-Za-z0-9-]", "?", str(user["login"])), handle))
    perm = resp.get("permission")
    if perm not in WRITE_PERMS:
        shown = perm if isinstance(perm, str) and re.fullmatch(r"[a-z]{1,16}", perm) else "desconocido"
        block("%s tiene permiso %s en %s/%s; hace falta write, maintain o admin." % (handle, shown, owner, repo))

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
