#!/usr/bin/env python3
"""repeat-tool-guard.py — SE-326 S1: detecta llamadas de tool repetidas idénticas.

Inspirado en deepseek-harness packages/guard/repeat-tool-reminder (SE-326).

Chain key = (tool_name, canonicalized args). Una llamada idéntica a la anterior
incrementa el contador consecutivo de esa (sesion, turno); una llamada distinta
lo resetea a 1. Al cruzar un threshold se imprime un recordatorio a stderr
(jamas bloquea). Las llamadas excluidas (bookkeeping) no incrementan ni resetean
la cadena.

Modo post (SE-326, por defecto): NUNCA bloquea, exit 0 siempre. Estado persistido por (sesion, turno) en
output/loop-guard/{session}.json — cada PostToolUse es un proceso nuevo, por lo
que la persistencia es obligatoria para que el guard funcione.

Modo pre (SE-445 S1, --mode pre): hook PreToolUse de agentes autonomos. La llamada
identica numero --block-at (3) sale con 2 y un mensaje que ordena escalar al padre
(Handback, SE-332); la numero --remind-at (2) solo emite un recordatorio. Una llamada
distinta, otro agente/sesion, o una pausa mayor que --window segundos reinician la
cadena. Estado en {session}.pre.json (separado del modo post: no hay doble conteo).

El estado no guarda argumentos: solo un HMAC con la clave local de guard_blocks.py (o, si
esa no sirve, con una propia en el directorio de estado). Directorio 0700 y ficheros 0600;
no se escribe a través de enlaces. Si dos llamadas no se pueden comparar (sin clave, clave
cambiada), una de la misma herramienta cuenta como repetida: se frena antes, nunca después.

Uso:
  repeat-tool-guard.py --session <id> [--turn <turn_id>] --tool <name> \\
      --args '<json args>' [--exclude 'tool_a,tool_b'] [--thresholds 3,5,8] \\
      [--preview 500] [--state-dir output/loop-guard] [--no-persist]
"""

import argparse
import hashlib
import hmac
import json
import os
import re
import stat
import sys
import tempfile
import time

DEFAULT_THRESHOLDS = [3, 5, 8]
DEFAULT_EXCLUDE = {"todo_write", "todowrite"}
DEFAULT_PREVIEW = 500
PRE_REMIND_AT = 2
PRE_BLOCK_AT = 3
PRE_WINDOW_SECONDS = 600
IDLE_SECONDS = 3600  # sin escrituras en este tiempo (o en --window, si es mayor): estado sin uso
SCRUB_BATCH = 200  # conversiones por llamada: el hook tiene un plazo de 5 s


def safe_name(raw: str) -> str:
    """Nombre de fichero seguro derivado del id de sesion (nunca una ruta)."""
    return re.sub(r"[^A-Za-z0-9._-]", "_", raw)[:96] or "default"


def build_block_message(tool: str, count: int) -> str:
    # Sin los argumentos: este mensaje acaba en el registro del plugin (savia-gates.jsonl).
    return (
        "\n[loop-guard] BLOQUEADO: misma llamada identica por "
        f"{count} veces consecutivas (autonomous-safety: misma accion 3+ veces).\n"
        f"- tool: {tool}\n"
        "No repitas la llamada. Handback (SE-332): escala al padre inmediato con lo que "
        "intentaste y por que no avanza; si no hay padre, termina en manual. "
        "Una llamada distinta reinicia la cadena. Si esperabas un cambio externo, "
        "varia la espera o usa Monitor en vez de repetir el sondeo.\n"
    )


def open_private_dir(path: str, idle: float | None = None) -> list[str]:
    """Crea el directorio de estado 0700, o le quita el acceso ajeno. Nunca añade permisos a la
    propietaria (uno de solo lectura sigue sin poder escribirse) y no acepta un enlace.

    Con `idle`, además cierra los ficheros abiertos y devuelve los estados propios sin escrituras
    en esos segundos. Es el único recorrido del directorio de cada llamada."""
    try:
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        os.mkdir(path, 0o700)
        os.chmod(path, 0o700)
    except FileExistsError:
        pass
    st = os.lstat(path)
    if not stat.S_ISDIR(st.st_mode):
        raise OSError(f"{path}: el directorio de estado no es un directorio real")
    stale: list[str] = []
    if not hasattr(os, "getuid"):
        return stale
    if st.st_mode & 0o077:
        os.chmod(path, stat.S_IMODE(st.st_mode) & 0o700)
    if idle is None:
        return stale
    with os.scandir(path) as entries:
        for entry in entries:
            try:
                info = entry.stat(follow_symlinks=False)
                if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                    continue
                if info.st_mode & 0o077:
                    os.chmod(entry.path, stat.S_IMODE(info.st_mode) & 0o700)
                if entry.name.endswith((".json", ".json.tmp")) and time.time() - info.st_mtime > idle:
                    stale.append(entry.path)
            except FileNotFoundError:  # temporal de otro proceso ya renombrado
                pass
    return stale


def scrub_idle(paths: list[str], key: bytes | None) -> None:
    """Quita los argumentos en claro de estados antiguos que ya nadie usa: ni borra ni cambia
    cuentas, marcas o fecha. Cualquier duda (ocupado, ilegible, cambiado) deja el fichero como
    está; nunca altera el veredicto de la llamada en curso."""
    if key is None:
        return
    done = 0  # solo las conversiones hechas: un fichero que no se puede convertir no gasta el tope
    for path in paths:
        if done >= SCRUB_BATCH:
            break
        lock = None
        try:
            # Sin la clave "canonical" no hay orden que quitar: ni se bloquea ni se analiza.
            with open(path, "rb") as fh:
                if b'"canonical"' not in fh.read():
                    continue
            if ".pre.json" in path:  # el modo pre escribe con este bloqueo: si está tomado, se deja
                import fcntl

                flags = os.O_WRONLY | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0)
                lock = os.open(path[: path.rindex(".json")] + ".lock", flags, 0o600)
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            before = os.lstat(path)
            state = load_state(path)
            if not all(isinstance(c, dict) for c in state.values()):
                continue
            if any(isinstance(c.get("canonical"), str) for c in state.values()):
                done += save_state(path, scrub(state, key), unchanged=before)
        except Exception:  # es limpieza: el fichero queda como estaba
            pass
        finally:
            if lock is not None:
                os.close(lock)


def load_keys(state_dir: str, create: bool = True) -> bytes | None:
    """Clave del HMAC: la de guard_blocks.py y, si falta o está dañada, una del directorio."""
    try:
        import guard_blocks
        from pathlib import Path

        key = guard_blocks.load_key()
        if key is None and create:
            key = guard_blocks.load_key(Path(state_dir) / ".key")
        return key
    except Exception:  # sin clave no se guarda huella: compare() frena antes
        return None


def fingerprint(key: bytes | None, text: str) -> str | None:
    if key is None:
        return None
    return hmac.new(key, text.encode("utf-8", "surrogatepass"), hashlib.sha256).hexdigest()


def seal(chain: dict, canonical: str | None, key: bytes | None) -> dict:
    """Entrada sin argumentos: huella y la identidad de la clave con que se calculó."""
    clean = {k: v for k, v in chain.items() if k not in ("canonical", "fp", "kid")}
    if key is not None and canonical is not None:
        clean["fp"] = fingerprint(key, canonical)
        clean["kid"] = fingerprint(key, "savia-repeat-key-id")[:12]
    return clean


def scrub(state: dict, key: bytes | None) -> dict:
    """Convierte las entradas del formato antiguo (argumentos en claro) antes de escribir."""
    out = {}
    for name, chain in state.items():
        if isinstance(chain, dict):
            old = chain.get("canonical")
            out[name] = seal(chain, old, key) if isinstance(old, str) else {
                k: v for k, v in chain.items() if k != "canonical"}
    return out


def same_call(chain: dict, tool: str, canonical: str, key: bytes | None) -> bool:
    if chain.get("tool") != tool:
        return False
    if isinstance(chain.get("canonical"), str):  # formato antiguo: comparación directa
        return chain["canonical"] == canonical
    if key is None or chain.get("kid") != fingerprint(key, "savia-repeat-key-id")[:12]:
        return True  # no comparable: se cuenta como repetida
    return chain.get("fp") == fingerprint(key, canonical)


def run_pre(args, exclude: set) -> int:
    """SE-445 S1: cuenta llamadas identicas consecutivas antes de ejecutarlas; bloquea en --block-at."""
    if args.tool.casefold() in exclude:
        return 0
    try:
        import fcntl
    except ImportError:  # sin flock el modo bloqueante no es fiable: no bloquear
        return 0
    base = os.path.join(args.state_dir, f"{safe_name(args.session)}.pre")
    canonical = canonicalize_args(normalize_bash_args(args.tool, args.args))
    key = args.agent or "-"
    now = time.time()
    try:
        stale = open_private_dir(args.state_dir, max(args.window, IDLE_SECONDS))
        flags = os.O_WRONLY | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0)
        with os.fdopen(os.open(base + ".lock", flags, 0o600), "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            secret = load_keys(args.state_dir)
            state = load_state(base + ".json")
            chain = state.get(key) or {}
            same = (
                same_call(chain, args.tool, canonical, secret)
                and now - chain.get("ts", 0) <= args.window
            )
            count = chain.get("count", 0) + 1 if same else 1
            state = scrub(state, secret)
            state[key] = seal({"tool": args.tool, "count": count, "ts": now}, canonical, secret)
            if not save_state(base + ".json", state):
                raise OSError("no se pudo escribir el estado")
            scrub_idle(stale, secret)
    except Exception as exc:  # fail-closed: sin contador persistido no hay guard
        print(
            "\n[loop-guard] BLOQUEADO: no puedo guardar el estado del contador de repeticiones "
            f"({type(exc).__name__}: {exc}). Sin estado el guard no puede limitar bucles; "
            "escala al padre (Handback, SE-332) o repara el directorio de estado.\n",
            file=sys.stderr,
        )
        return 2
    if count >= args.block_at:
        print(build_block_message(args.tool, count), file=sys.stderr)
        return 2
    if count >= args.remind_at:
        print(
            "\n[loop-guard] Llamada identica repetida "
            f"({count}/{args.block_at} antes de bloqueo). Analiza el resultado anterior y "
            "cambia de enfoque o de argumentos en lugar de repetirla.\n",
            file=sys.stderr,
        )
    return 0


def normalize_bash_args(tool: str, raw: str) -> str:
    """Bash: la clave ignora description/timeout/run_in_background y los espacios del comando."""
    if tool.casefold() != "bash":
        return raw
    try:
        parsed = json.loads(raw)
    except (json.JSONDecodeError, TypeError):
        return raw
    if not isinstance(parsed, dict) or not isinstance(parsed.get("command"), str):
        return raw
    return json.dumps({"command": " ".join(parsed["command"].split())})


def canonicalize_args(raw: str) -> str:
    """Canonicaliza args: deep key-sort + json.dumps. Args en distinto orden = iguales."""
    if not raw or raw.strip() == "":
        return ""
    try:
        parsed = json.loads(raw)
    except (json.JSONDecodeError, TypeError):
        return raw.strip()
    return json.dumps(parsed, sort_keys=True, separators=(",", ":"))


def load_state(path: str) -> dict:
    if not os.path.exists(path):
        return {}
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except (OSError, json.JSONDecodeError):
        return {}


def save_state(path: str, state: dict, unchanged: os.stat_result | None = None) -> bool:
    """Persiste el estado; devuelve False si no pudo (el modo pre lo trata como fallo cerrado).

    Con `unchanged` (estado de otra sesión) conserva la fecha y no reemplaza un fichero que haya
    cambiado desde esa lectura."""
    tmp = None
    try:
        open_private_dir(os.path.dirname(path) or ".")
        # mkstemp: fichero nuevo 0600 con nombre propio; nunca abre uno (o un enlace) ya existente.
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path) or ".", suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(state, fh, ensure_ascii=False)
        if unchanged is not None:
            os.utime(tmp, ns=(unchanged.st_atime_ns, unchanged.st_mtime_ns))
            now = os.lstat(path)
            if (now.st_ino, now.st_mtime_ns) != (unchanged.st_ino, unchanged.st_mtime_ns):
                os.unlink(tmp)
                return False
        os.replace(tmp, path)
        return True
    except OSError:
        if tmp and os.path.exists(tmp):
            os.unlink(tmp)
        return False


def build_reminder(tool: str, count: int, preview: int, canonical: str) -> str:
    snippet = canonical
    if len(snippet) > preview:
        snippet = snippet[:preview] + f"\u2026 (+{len(canonical) - preview} more chars)"
    return (
        "\n[loop-guard] Repeated tool call detected:\n"
        f"- tool: {tool}\n"
        f"- consecutive_calls: {count}\n"
        f"- arguments: {snippet}\n"
        "Carefully analyze the previous result before calling again: "
        "if the task is not complete, try a different approach or different "
        "arguments instead of repeating the call.\n"
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--session", required=True, help="session id (CLAUDE_SESSION_ID)")
    parser.add_argument("--turn", default="", help="turn id (CLAUDE_TURN_ID) — resets chain on change")
    parser.add_argument("--tool", required=True, help="tool name")
    parser.add_argument("--args", default="", help="tool args as JSON string")
    parser.add_argument("--exclude", default="", help="comma-separated tool names excluded from chain")
    parser.add_argument("--thresholds", default="", help="comma-separated ascending thresholds")
    parser.add_argument("--preview", type=int, default=DEFAULT_PREVIEW, help="args preview cap")
    parser.add_argument("--state-dir", default="output/loop-guard")
    parser.add_argument("--no-persist", action="store_true",
                        help="NO persistir estado (cada PostToolUse es un proceso nuevo; el guard exige persistencia)")
    parser.add_argument("--mode", choices=("post", "pre"), default="post",
                        help="post: recordatorios, nunca bloquea (SE-326). pre: bloquea en --block-at (SE-445 S1)")
    parser.add_argument("--agent", default="", help="id de subagente: cadenas separadas por agente (modo pre)")
    parser.add_argument("--remind-at", type=int, default=PRE_REMIND_AT)
    parser.add_argument("--block-at", type=int, default=PRE_BLOCK_AT)
    parser.add_argument("--window", type=int, default=PRE_WINDOW_SECONDS,
                        help="segundos; una pausa mayor reinicia la cadena (modo pre)")
    parser.add_argument("--emit-telemetry", default="", help="path to otel-emit.sh (optional)")
    args = parser.parse_args()

    thresholds = sorted(set(DEFAULT_THRESHOLDS))
    if args.thresholds.strip():
        try:
            parsed = [int(t) for t in args.thresholds.split(",") if t.strip()]
            if parsed and all(t >= 2 for t in parsed) and len(parsed) == len(set(parsed)):
                thresholds = sorted(parsed)
        except ValueError:
            pass

    exclude = set(DEFAULT_EXCLUDE)
    if args.exclude.strip():
        exclude |= {t.strip().casefold() for t in args.exclude.split(",") if t.strip()}

    if args.mode == "pre":
        return run_pre(args, exclude)

    # bookkeeping tools are transparent to the chain
    if args.tool.casefold() in exclude:
        return 0

    key = f"{args.session}:::{args.turn or 'default'}"

    # estado por (sesion, turno); persistido SIEMPRE (cada PostToolUse es proceso nuevo)
    # Igual que el modo pre: el id de sesión es un nombre de fichero, nunca una ruta.
    state_path = os.path.join(args.state_dir, f"{safe_name(args.session)}.json")
    state = load_state(state_path) if not args.no_persist else {}

    chain = state.get(key)
    if chain is None or chain.get("turn") != args.turn:
        chain = {"turn": args.turn, "tool": None, "count": 0}

    canonical = canonicalize_args(args.args)

    secret, stale = None, []
    if not args.no_persist:
        try:
            stale = open_private_dir(args.state_dir, max(args.window, IDLE_SECONDS))
            secret = load_keys(args.state_dir)
        except OSError:
            pass  # save_state volverá a fallar; el modo post nunca bloquea

    if same_call(chain, args.tool, canonical, secret):
        chain["count"] += 1
    else:
        chain["tool"] = args.tool
        chain["count"] = 1

    hit_threshold = chain["count"] in thresholds
    if not args.no_persist:
        state = scrub(state, secret)
        state[key] = seal(chain, canonical, secret)
        save_state(state_path, state)
        scrub_idle(stale, secret)

    if hit_threshold:
        first = chain["count"] == thresholds[0]
        if first:
            print(
                "\n[loop-guard] You are repeating the exact same tool call with identical "
                "arguments. Carefully analyze the previous result before calling again: "
                "if the task is not complete, try a different approach or different "
                "arguments instead of repeating the call.\n",
                file=sys.stderr,
            )
        else:
            print(build_reminder(args.tool, chain["count"], args.preview, canonical), file=sys.stderr)

        if args.emit_telemetry and os.path.exists(args.emit_telemetry):
            try:
                import subprocess

                subprocess.run(
                    [
                        "bash",
                        args.emit_telemetry,
                        "savia.loop-guard",
                        f"tool={args.tool}",
                        f"run_length={chain['count']}",
                        f"threshold={chain['count']}",
                    ],
                    capture_output=True,
                    check=False,
                )
            except Exception:
                pass

    return 0


if __name__ == "__main__":
    sys.exit(main())
