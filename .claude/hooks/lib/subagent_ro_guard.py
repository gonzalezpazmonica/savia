#!/usr/bin/env python3
"""subagent_ro_guard.py — núcleo del guard de subagentes de solo lectura (SE-146, PreToolUse).

Entrada: el payload JSON del hook por stdin. Salida: una decisión `deny` en JSON, o nada (pasa).

Un subagente es de solo lectura si las cabeceras `tools:` de su fichero en .claude/agents declaran solo
Read, Glob y Grep (la lista sale de ahí, no se escribe a mano). Un agente con `read_only_except:` en su
cabecera se trata como de solo lectura salvo escritura (Write, Edit) en las rutas que declara: su informe
(CRIT-035). A un subagente de solo lectura se le niega Write, Edit, MultiEdit y NotebookEdit, y Bash salvo
que cada orden sea una lectura conocida. Es el mismo principio que dome-guard: no se enumeran formas
peligrosas, se enumeran las seguras.

Fallo cerrado: un subagente (con `agent_id`) sin tipo legible, un tipo con caracteres raros, un directorio de
agentes ausente, una cabecera ilegible o un error del propio guard niegan las escrituras. Un tipo sin fichero
de agente pasa (un agente integrado o de un plugin), salvo que su nombre acabe en -judge, -auditor o
-reviewer: se trata como revisor. Sin `agent_id` ni `agent_type` (sesión principal) no decide nada.

Adaptado de subagent-read-only-guard.py de davila7/claude-code-templates (MIT), reescrito para las cabeceras
de Savia; el análisis de órdenes reutiliza el de dome_guard.py. Límites: no cubre herramientas MCP, y un
`git diff` con textconv o fsmonitor configurados en el repo ejecuta el programa configurado.
"""
import fnmatch
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import dome_guard as dg  # noqa: E402

RO_TOOLS = {"read", "glob", "grep"}
WRITE_TOOLS = {"write", "edit", "multiedit", "notebookedit", "apply_patch", "patch"}
PATH_KEYS = ("file_path", "notebook_path", "filePath", "path")
TYPE_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,80}")
REVIEWER_NAME = re.compile(r"-(judge|auditor|reviewer)$")

# Lecturas que no escriben ni ejecutan otro programa con los argumentos que se aceptan abajo.
READERS = {"cat", "ls", "head", "tail", "wc", "stat", "du", "diff", "nl", "pwd", "echo", "printf", "true",
           "false", "basename", "dirname", "realpath", "readlink", "which", "sha256sum", "md5sum", "cut",
           "tr", "jq", "grep", "test", "[", "cd", "sort", "find", "rg", "git", "gh"}
WRAPPERS_OK = {"timeout", "time", "nice"}
FIND_WRITES = {"-delete", "-exec", "-execdir", "-ok", "-okdir", "-fprint", "-fprint0", "-fprintf", "-fls"}
GIT_READ = set(dg.GIT_READ) | {"merge-base", "rev-list", "describe", "name-rev", "for-each-ref", "diff-tree",
                               "diff-index", "show-ref", "version"}
GIT_BAD_ARG = re.compile(r"^(--ou|--op|-[A-Za-z0-9]*O)")
GH_READ = {("pr", "view"), ("pr", "diff"), ("pr", "list"), ("pr", "checks"), ("pr", "status"),
           ("issue", "view"), ("issue", "list"), ("issue", "status"), ("run", "view"), ("run", "list")}


def deny(reason: str) -> None:
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": reason}}, ensure_ascii=False))


# ── Cabeceras de agente ───────────────────────────────────────────────────────

def _scalar_items(text: str) -> list[str]:
    text = text.strip()
    if text.startswith("[") and text.endswith("]"):
        text = text[1:-1]
    return [t.strip().strip("'\"") for t in text.split(",") if t.strip().strip("'\"")]


def header_values(path: str, key: str):
    """Valores de `key` en la cabecera del agente: None si no está; ValueError si no se entiende.

    Admite lista en línea (`tools: [Read, Glob]`), lista en bloque (`- Read`), texto separado por comas y mapa
    (`read: true`, `bash: false`; cuentan los que valen true)."""
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    if not lines or lines[0].strip() != "---":
        raise ValueError("sin cabecera")
    end = next((i for i, ln in enumerate(lines[1:], start=1) if ln.strip() == "---"), None)
    if end is None:
        raise ValueError("cabecera sin cerrar")
    head = lines[1:end]
    for n, ln in enumerate(head):
        m = re.match(r"^" + re.escape(key) + r":\s*(.*?)\s*$", ln)
        if not m:
            continue
        if m.group(1):
            return _scalar_items(m.group(1))
        out: list[str] = []
        for nxt in head[n + 1:]:
            if not nxt.strip():
                continue
            if not nxt.startswith((" ", "\t", "-")):
                break
            item = nxt.strip()
            if item.startswith("-"):
                out.append(item[1:].strip().strip("'\""))
            else:
                kv = re.match(r"^([A-Za-z_*]+)\s*:\s*(\S+)\s*$", item)
                if not kv:
                    raise ValueError("lista ilegible")
                if kv.group(2).lower() == "true":
                    out.append(kv.group(1))
        if not out:
            raise ValueError("lista vacía")
        return out
    return None


def classify(agent_type: str, agents_dir: str):
    """('pass', '') | ('ro', rutas_de_informe) | ('closed', motivo)."""
    if not TYPE_RE.fullmatch(agent_type):
        return "closed", "el tipo del subagente no es un nombre legible"
    if not os.path.isdir(agents_dir):
        return "closed", "no se encuentra el directorio de agentes"
    path = os.path.join(agents_dir, agent_type + ".md")
    if not os.path.isfile(path):
        if REVIEWER_NAME.search(agent_type):
            return "ro", []
        return "pass", ""
    try:
        tools = header_values(path, "tools")
        exceptions = header_values(path, "read_only_except") or []
    except (OSError, ValueError, UnicodeDecodeError) as exc:
        return "closed", f"no se pudo leer la cabecera de {agent_type}: {exc}"
    if tools is None:
        return "pass", ""
    names = {re.split(r"[(\s]", t, maxsplit=1)[0].lower() for t in tools}
    if names and names <= RO_TOOLS:
        return "ro", []
    if exceptions:
        return "ro", exceptions
    return "pass", ""


# ── Órdenes de Bash ───────────────────────────────────────────────────────────

def _check_words(words: list[str]) -> str | None:
    """Motivo si la orden no es una lectura conocida; None si lo es."""
    if not words:
        return None
    prog, args = words[0], words[1:]
    if prog == "$" or "/" in prog:
        return f"programa no literal o con ruta: {prog}"
    if prog in WRAPPERS_OK:
        return _check_words(dg.unwrap(words))
    if prog in dg.SHELLS:
        return None if len(args) == 2 and args[0] == "-c" else f"{prog} sin -c"
    if prog == "eval":
        return None
    if prog not in READERS:
        return f"{prog} no está entre las lecturas conocidas"
    if prog == "sort" and any(a.startswith("--output") or a.startswith("--compress-program")
                              or (a.startswith("-") and not a.startswith("--") and "o" in a) for a in args):
        return "sort escribe con -o"
    if prog == "find" and any(a in FIND_WRITES for a in args):
        return "find con acción de escritura o ejecución"
    if prog == "rg" and any(a.startswith(("--pre", "--hostname-bin")) for a in args):
        return "rg ejecuta un programa externo"
    if prog == "git":
        i = 0
        while i < len(args) and args[i].startswith("-"):
            if args[i] == "-C" and i + 1 < len(args):
                i += 2
            elif args[i] in ("--no-pager", "--no-optional-locks", "-P"):
                i += 1
            else:
                return f"git con la opción global {args[i]}"
        if i >= len(args) or args[i] not in GIT_READ:
            return "git con un subcomando que no es de lectura"
        if any(GIT_BAD_ARG.match(a) for a in args[i:]):
            return "git con una opción que escribe o ejecuta"
    if prog == "gh":
        pos = [a for a in args if not a.startswith("-")]
        if tuple(pos[:2]) not in GH_READ or any(a in ("--web", "-w") for a in args):
            return "gh con un subcomando que no es de lectura"
    return None


def bash_unsafe(command: str) -> str | None:
    """Motivo si la orden puede escribir o no se puede analizar; None si todo son lecturas conocidas."""
    try:
        cmds = dg.flatten(dg.parse(command))
    except Exception as exc:  # ParseError, recursión, lo que sea: no se sabe qué hace
        return f"la orden no se puede analizar ({exc})"
    if not cmds:
        return "orden vacía"
    for c in cmds:
        if c["words"] and c["assigns"]:
            return "asignación de entorno antes de una orden"
        if dg.outputs(c):
            return "redirección de salida a un fichero"
        if c["control"]:
            continue
        reason = _check_words([dg.lit_or_dollar(w) for w in c["words"]])
        if reason:
            return reason
    return None


# ── Decisión ──────────────────────────────────────────────────────────────────

def path_allowed(raw: str, cwd: str, root: str, globs: list[str]) -> bool:
    """La ruta, resuelta (enlaces incluidos), cae bajo la raíz y casa con una de las rutas de informe."""
    if not raw or not globs:
        return False
    full = raw if os.path.isabs(raw) else os.path.join(cwd or root, raw)
    resolved = dg.resolve(full)
    base = dg.resolve(root)
    if not dg.under(resolved, base):
        return False
    rel = "/".join(dg.split_path(resolved)[1][len(dg.split_path(base)[1]):])
    return any(fnmatch.fnmatchcase(rel, g.lstrip("./")) for g in globs)


def decide(payload: dict, root: str, agents_dir: str):
    """Motivo de la denegación, o None si la llamada pasa."""
    agent_type = payload.get("agent_type")
    agent_id = payload.get("agent_id")
    tool = payload.get("tool_name")
    if not isinstance(tool, str):
        tool = ""
    has_type = isinstance(agent_type, str) and agent_type != ""
    if not has_type:
        if agent_id in (None, ""):
            return None  # sesión principal
        kind, info = "closed", "el subagente no trae tipo"
    else:
        kind, info = classify(agent_type, agents_dir)
    if kind == "pass":
        return None
    t = tool.lower()
    is_bash = t == "bash"
    if t not in WRITE_TOOLS and not is_bash:
        return None
    who = agent_type if has_type else "sin tipo"
    tail = " Devuelve el hallazgo a quien te lanzó: escribe quien tiene permiso (SE-146, handback)."
    tool_input = payload.get("tool_input")
    if kind == "closed":
        return f"Subagente de solo lectura (fallo cerrado, {info}): {tool} denegado.{tail}"
    if is_bash:
        cmd = tool_input.get("command") if isinstance(tool_input, dict) else None
        if not isinstance(cmd, str):
            return f"El subagente «{who}» es de solo lectura y la orden no se puede leer: Bash denegado.{tail}"
        reason = bash_unsafe(cmd)
        if reason:
            return f"El subagente «{who}» es de solo lectura: Bash denegado ({reason}).{tail}"
        return None
    paths = [tool_input[k] for k in PATH_KEYS if isinstance(tool_input, dict) and isinstance(tool_input.get(k), str)]
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else root
    if t in ("write", "edit") and info and paths and all(path_allowed(p, cwd, root, info) for p in paths):
        return None
    where = f" salvo en {', '.join(info)}" if info else ""
    return f"El subagente «{who}» es de solo lectura{where}: {tool} denegado.{tail}"


def main(argv: list[str]) -> int:
    root = argv[argv.index("--root") + 1] if "--root" in argv else os.getcwd()
    agents_dir = os.environ.get("SAVIA_AGENTS_DIR") or os.path.join(root, ".claude", "agents")
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8"))
        if not isinstance(payload, dict):
            raise ValueError("payload no es un objeto")
        reason = decide(payload, root, agents_dir)
    except Exception as exc:  # fallo cerrado: aquí solo se llega con campos de agente en el payload
        reason = f"Guard de subagentes de solo lectura: error interno ({type(exc).__name__}); escritura denegada"
    if reason:
        deny(reason)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
