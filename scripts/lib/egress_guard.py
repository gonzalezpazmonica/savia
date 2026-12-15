#!/usr/bin/env python3
"""egress_guard.py — egreso de datos por Bash, fail-closed (auditoría aud5 luna, CRIT-001).

Política: ninguna orden Bash del agente puede enviar el contenido de un fichero, de stdin
o de una sustitución de comandos a un destino que no sea el propio equipo. No se intenta
adivinar si el fichero es N3+: si la orden sube algo a la red, se bloquea.
Se permite: descargas sin cuerpo (curl/wget GET), destinos de loopback, ssh/git/gh sin carga.

Uso:  echo "<orden>" | python3 egress_guard.py        → exit 2 + motivo en stderr si bloquea
      from egress_guard import check; check(cmd) → (bloquea: bool, motivo: str)
Limitación declarada: no analiza el contenido de scripts invocados por ruta (python x.py).
"""
from __future__ import annotations

import re
import shlex
import sys

LOOPBACK = re.compile(r"^(?:[a-z][a-z0-9+.-]*://)?(?:[^@/]*@)?(?:localhost|127(?:\.\d{1,3}){3}|\[?::1\]?)(?:[:/?#]|$)", re.I)

# Herramientas que solo sirven para sacar datos o abrir canales: bloqueo salvo -z / -l / loopback.
CHANNEL_TOOLS = {"nc", "ncat", "netcat", "socat", "telnet", "tftp", "ftp", "sftp", "lftp",
                 "rclone", "s3cmd", "azcopy", "megacmd", "mc", "mail", "mailx", "sendmail",
                 "mutt", "msmtp", "swaks", "ssmtp", "curlftpfs"}
REMOTE_COPY = {"scp", "rsync"}
INTERPRETERS = {"python", "python3", "node", "nodejs", "perl", "ruby", "php", "deno", "bun", "lua", "pwsh", "powershell"}
NET_INDICATORS = re.compile(
    r"(socket|urllib|requests\.|httpx|aiohttp|http\.client|ftplib|smtplib|paramiko|boto3|"
    r"fetch\s*\(|XMLHttpRequest|net/http|Net::HTTP|LWP|IO::Socket|curl_exec|file_get_contents\s*\(\s*['\"]https?|"
    r"require\(['\"](?:https?|net|tls|dgram)['\"]\)|from\s+['\"](?:node:)?(?:https?|net|tls)['\"]|"
    r"WebSocket|Invoke-WebRequest|Invoke-RestMethod|\bnc\s|/dev/(?:tcp|udp))", re.I)
WRAPPERS = {"sudo", "doas", "env", "command", "nohup", "time", "exec", "xargs", "nice", "ionice",
            "stdbuf", "setsid", "timeout", "builtin", "busybox", "then", "do", "else", "if", "while", "until", "!", "{"}
SHELLS = {"sh", "bash", "zsh", "dash", "ksh"}

CURL_BODY_LONG = ("--data", "--data-binary", "--data-raw", "--data-ascii", "--data-urlencode", "--json",
                  "--form", "--form-string", "--upload-file", "--upload", "--variable")
CURL_ARG_SHORT = set("oHuXAeKmbcDwxyYzCErtUpPQqTdFhVvLsSkf")  # solo se usa para detener el cluster
CURL_SHORT_WITH_ARG = set("oHuXAeKmbcDwxyYzCErtUpPQ")
CURL_SHORT_BODY = set("dFT")
WGET_BODY = ("--post-file", "--post-data", "--body-file", "--body-data")


def _blocked(msg: str) -> tuple[bool, str]:
    return True, f"BLOQUEADO [egreso]: {msg}. Ningún dato puede salir de la máquina por Bash; usa una capacidad mediada."


def _is_loopback(arg: str) -> bool:
    return bool(LOOPBACK.match(arg.strip("'\"")))


def _split(command: str):
    """Segmentos [(operador_previo, tokens)] con shlex; None si no se puede tokenizar."""
    lex = shlex.shlex(command, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    lex.commenters = ""
    try:
        toks = list(lex)
    except ValueError:
        return None
    segs, cur, op = [], [], ""
    for t in toks:
        if t and set(t) <= set("|&;()<>") :
            if cur:
                segs.append((op, cur))
                cur = []
            op = t
            # redirecciones de entrada: la marcamos en el segmento siguiente
            continue
        cur.append(t)
    if cur:
        segs.append((op, cur))
    return segs


KNOWN = (CHANNEL_TOOLS | REMOTE_COPY | INTERPRETERS | SHELLS
         | {"curl", "wget", "ssh", "aws", "gsutil", "az", "gcloud", "gh", "eval"})
_ASSIGN = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")


def _strip_prefix(tokens: list[str]) -> list[str]:
    """Quita VAR=x y wrappers con sus opciones y argumentos (sudo -u root, timeout 5, env -u X)."""
    i = 0
    while i < len(tokens) and _ASSIGN.match(tokens[i]):
        i += 1
    if i < len(tokens) and tokens[i] in WRAPPERS:
        for j in range(i, len(tokens)):
            if tokens[j].rsplit("/", 1)[-1] in KNOWN:
                return tokens[j:]
        while i < len(tokens) and (tokens[i] in WRAPPERS or tokens[i].startswith("-") or _ASSIGN.match(tokens[i])
                                   or re.fullmatch(r"\d+[smhd]?", tokens[i])):
            i += 1
    return tokens[i:]


def _curl(args: list[str]) -> tuple[bool, str] | None:
    body, urls = False, []
    i = 0
    while i < len(args):
        a = args[i]
        if a.startswith("--"):
            name = a.split("=", 1)[0]
            if name in CURL_BODY_LONG or name.startswith("--data"):
                body = True
        elif a.startswith("-") and len(a) > 1:
            for ch in a[1:]:
                if ch in CURL_SHORT_BODY:
                    body = True
                if ch in CURL_SHORT_WITH_ARG:
                    break
        elif not a.startswith("@") and ("://" in a or re.match(r"^(?:[\w-]+\.)+[\w-]+(?::\d+)?(?:/|$)|^localhost\b|^\[?::1", a)):
            urls.append(a)
        i += 1
    redirect = any(x in ("-x", "--proxy", "--resolve", "--connect-to", "-K", "--config", "--next", "--socks5")
                   or x.startswith(("--proxy=", "--resolve=", "--connect-to=", "--socks")) for x in args)
    if body and (redirect or not (urls and all(_is_loopback(u) for u in urls))):
        return _blocked("curl con cuerpo/fichero (-d/-F/-T/--data*/--json/--upload-file) hacia un destino no local")
    return None


def _wget(args: list[str]) -> tuple[bool, str] | None:
    urls = [a for a in args if not a.startswith("-")]
    if any(a.split("=", 1)[0] in WGET_BODY for a in args) and not (urls and all(_is_loopback(u) for u in urls)):
        return _blocked("wget con --post-file/--post-data/--body-file hacia un destino no local")
    return None


def _remote_spec(a: str) -> bool:
    if a.startswith("-"):
        return False
    if re.match(r"^[a-z][a-z0-9+.-]*://", a, re.I):
        return not _is_loopback(a)
    return bool(re.match(r"^(?:[^@/\s:]+@)?[^/\s:]+:", a)) and not a.startswith(("./", "/")) \
        and not _is_loopback(a.split(":", 1)[0])


def _check_segment(op: str, tokens: list[str], depth: int) -> tuple[bool, str] | None:
    tokens = _strip_prefix(tokens)
    if not tokens:
        return None
    name = tokens[0].rsplit("/", 1)[-1]
    args = tokens[1:]
    piped_in = op == "|"

    if name in SHELLS and "-c" in args:
        idx = args.index("-c")
        if idx + 1 < len(args) and depth < 4:
            return check_depth(args[idx + 1], depth + 1)
    if name == "eval" and depth < 4:
        return check_depth(" ".join(args), depth + 1)
    if name in CHANNEL_TOOLS:
        if name in {"nc", "ncat", "netcat"} and any(re.fullmatch(r"-[a-zA-Z]*[zl][a-zA-Z]*", a) for a in args) \
                and not piped_in:
            return None
        rest = [a for a in args if not a.startswith("-")]
        if rest and all(_is_loopback(r) for r in rest[:1]):
            return None
        return _blocked(f"canal de salida `{name}`")
    if name == "curl":
        return _curl(args)
    if name == "wget":
        return _wget(args)
    if name in REMOTE_COPY:
        if any(_remote_spec(a) for a in args):
            return _blocked(f"`{name}` con destino/origen remoto")
        return None
    if name == "ssh" and piped_in:
        return _blocked("flujo canalizado hacia `ssh`")
    if name == "aws" and re.search(r"\bs3(api)?\b", " ".join(args)) and re.search(r"\b(cp|sync|mv|put-object)\b", " ".join(args)):
        return _blocked("subida con aws s3")
    if name in {"gsutil", "az", "gcloud"} and re.search(r"\b(cp|rsync|upload|mv)\b", " ".join(args)):
        return _blocked(f"subida con `{name}`")
    if name == "gh":
        j = " ".join(args)
        if re.match(r"gist\s+create", j) or ("api" in args and re.search(r"--input\b|(?:^|\s)-[fF]\s*\S+=@", j)):
            return _blocked("gh gist create / gh api con fichero")
    if name in INTERPRETERS:
        return None  # se evalúa sobre el texto completo en check_depth
    return None


def check_depth(command: str, depth: int = 0) -> tuple[bool, str]:
    if not command or not command.strip():
        return False, ""
    if re.search(r"/dev/(?:tcp|udp)/", command):
        return _blocked("redirección a /dev/tcp o /dev/udp")
    # sustituciones de comandos: se analizan como órdenes propias
    if depth < 4:
        for m in re.finditer(r"\$\(([^()]*)\)|`([^`]*)`", command):
            r = check_depth(m.group(1) or m.group(2) or "", depth + 1)
            if r[0]:
                return r
    segs = _split(command)
    if segs is None:
        # No se puede tokenizar: fail-closed solo si menciona una herramienta de red.
        if re.search(r"\b(curl|wget|nc|ncat|socat|scp|rsync|sftp|ftp|ssh|rclone|aws|gsutil|mail|telnet)\b", command):
            return _blocked("orden con herramienta de red que no se puede analizar")
        return False, ""
    interp = False
    for op, toks in segs:
        r = _check_segment(op, toks, depth)
        if r and r[0]:
            return r
        core = _strip_prefix(toks)
        if core and core[0].rsplit("/", 1)[-1] in INTERPRETERS:
            interp = True
    if interp:
        stripped = re.sub(r"(?:https?|wss?)://(?:localhost|127(?:\.\d{1,3}){3}|\[::1\])\S*", "", command, flags=re.I)
        if NET_INDICATORS.search(stripped):
            return _blocked("intérprete con código de red en línea")
    return False, ""


def check(command: str) -> tuple[bool, str]:
    return check_depth(command, 0)


def main() -> int:
    cmd = sys.stdin.read()
    blocked, why = check(cmd)
    if blocked:
        print(why, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
