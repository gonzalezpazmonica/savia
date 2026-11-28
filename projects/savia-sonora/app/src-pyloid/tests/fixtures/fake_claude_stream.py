#!/usr/bin/env python3
"""Sesión de Claude FALSA para los tests de SE-537 S1.

Imita `claude -p --input-format stream-json --output-format stream-json
--include-partial-messages --verbose`: lee un mensaje JSON por línea en stdin y
contesta por stdout con líneas JSON del mismo formato que la CLI (system/init,
stream_event con text_delta, assistant, result).

No es la CLI real. La forma de los mensajes sigue la medición de Claude Code
2.1.330 en Linux (docs/evidence/se537/s0-medicion-stream-json.md, rama
agent/docs-20261128-se537-medicion): un system/init por turno,
system/permission_denied, system/api_retry y result con is_error.

Disparadores por el texto del turno:
- contiene «PERMISO»: pide una herramienta que necesita permiso y el turno
  termina con `permission_denials` (lo que hace -p sin permiso concedido).
- contiene «CONTROL»: emite un `control_request` can_use_tool y espera la
  respuesta en stdin antes de cerrar el turno; anota la decisión.
- contiene «MUERE»: el proceso sale con código 3 a mitad de turno.
- contiene «FRASES»: contesta «Primera frase. Segunda frase.» en tres partes.
- contiene «LARGO»: emite una parte y espera; un `control_request`
  interrupt corta el turno sin salir del proceso. Con «FRASES» además, la
  parte emitida es «Primera frase. ».
- contiene «SINRED»: emite system/api_retry y termina con un result
  subtype success + is_error true (lo medido sin red).

Variables de entorno:
- FAKE_CLAUDE_LOG: fichero donde anota cada línea recibida (JSON por línea).
- FAKE_CLAUDE_EXIT_AT_START=1: sale nada más arrancar (sesión caída).
- FAKE_CLAUDE_GATE: tras la primera parte del texto espera a que exista ese
  fichero (máximo 10 s); sirve para interrumpir la voz a mitad de turno.
"""

import json
import os
import sys
import time
import uuid


def out(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def log(obj):
    path = os.environ.get("FAKE_CLAUDE_LOG")
    if path:
        with open(path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(obj, ensure_ascii=False) + "\n")


def wait_gate():
    """With FAKE_CLAUDE_GATE, pause after the first piece until the file exists."""
    gate = os.environ.get("FAKE_CLAUDE_GATE")
    if not gate:
        return
    deadline = time.monotonic() + 10
    while not os.path.exists(gate) and time.monotonic() < deadline:
        time.sleep(0.01)


def text_of(msg):
    content = (msg.get("message") or {}).get("content")
    if isinstance(content, str):
        return content
    parts = []
    for block in content or []:
        if isinstance(block, dict) and block.get("type") == "text":
            parts.append(block.get("text", ""))
    return "".join(parts)


def main():
    if os.environ.get("FAKE_CLAUDE_EXIT_AT_START") == "1":
        sys.exit(2)
    session_id = "fake-" + uuid.uuid4().hex[:8]
    if "--resume" in sys.argv:
        session_id = sys.argv[sys.argv.index("--resume") + 1]
    log({"argv": sys.argv[1:], "cwd": os.getcwd(), "pid": os.getpid()})
    out({"type": "system", "subtype": "init", "session_id": session_id,
         "cwd": os.getcwd()})
    turn = 0
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        msg = json.loads(line)
        log({"received": msg, "pid": os.getpid()})
        if msg.get("type") != "user":
            continue
        turn += 1
        text = text_of(msg)
        # Medido: cada turno emite otro system/init con el mismo session_id.
        out({"type": "system", "subtype": "init", "session_id": session_id,
             "cwd": os.getcwd()})
        if "SINRED" in text:
            for attempt in (1, 2):
                out({"type": "system", "subtype": "api_retry", "attempt": attempt,
                     "max_retries": 10, "retry_delay_ms": 512, "error_status": None,
                     "error": "unknown", "session_id": session_id})
            out({"type": "result", "subtype": "success", "is_error": True,
                 "session_id": session_id, "pid": os.getpid(),
                 "result": "API Error: Can't reach the API server — check your internet or DNS (EAI_AGAIN)"})
            continue
        if "MUERE" in text:
            out({"type": "stream_event", "session_id": session_id,
                 "event": {"type": "content_block_delta", "index": 0,
                           "delta": {"type": "text_delta", "text": "Empie"}}})
            sys.exit(3)
        if "LARGO" in text:
            # Generación larga: emite una parte y espera la siguiente línea de
            # stdin. Si es un interrupt (medido: confirmación en ~10 ms, user
            # «[Request interrupted by user]» y result error_during_execution),
            # corta el turno y el proceso SIGUE vivo para el siguiente.
            out({"type": "stream_event", "session_id": session_id,
                 "event": {"type": "content_block_delta", "index": 0,
                           "delta": {"type": "text_delta",
                                     # Con «FRASES» la parte es una frase entera:
                                     # la voz ya suena cuando llega el interrupt.
                                     "text": "Primera frase. " if "FRASES" in text
                                     else "Contando: uno "}}})
            nxt = json.loads(sys.stdin.readline() or "{}")
            log({"received": nxt, "pid": os.getpid()})
            req = nxt.get("request") or {}
            if nxt.get("type") == "control_request" and req.get("subtype") == "interrupt":
                out({"type": "control_response", "response": {
                    "subtype": "success", "request_id": nxt.get("request_id"),
                    "response": {"still_queued": []}}})
                out({"type": "user", "session_id": session_id, "message": {
                    "role": "user", "content": [
                        {"type": "text", "text": "[Request interrupted by user]"}]}})
                out({"type": "result", "subtype": "error_during_execution",
                     "is_error": False, "session_id": session_id, "pid": os.getpid()})
                continue
        denials = []
        if "PERMISO" in text:
            out({"type": "assistant", "session_id": session_id, "message": {
                "role": "assistant", "content": [
                    {"type": "tool_use", "id": "tu_1", "name": "Bash",
                     "input": {"command": "gh pr list"}}]}})
            out({"type": "system", "subtype": "permission_denied", "session_id": session_id,
                 "tool_name": "Bash", "tool_use_id": "tu_1",
                 "message": "gh in '/tmp' needs approval."})
            out({"type": "user", "session_id": session_id, "message": {
                "role": "user", "content": [
                    {"type": "tool_result", "tool_use_id": "tu_1", "is_error": True,
                     "content": "Claude requested permissions to use Bash, but you haven't granted it yet."}]}})
            denials = [{"tool_name": "Bash", "tool_use_id": "tu_1",
                        "tool_input": {"command": "gh pr list"}}]
        if "CONTROL" in text:
            out({"type": "control_request", "request_id": "req_1", "request": {
                "subtype": "can_use_tool", "tool_name": "Bash",
                "input": {"command": "ls /tmp"}}})
            reply = json.loads(sys.stdin.readline())
            log({"control_reply": reply, "pid": os.getpid()})
        pieces = [f"Turno {turn}: ", "hola ", "desde ", "la sesión."]
        if "FRASES" in text:
            pieces = ["Primera frase. ", "Segunda ", "frase."]
        for i, piece in enumerate(pieces):
            out({"type": "stream_event", "session_id": session_id,
                 "event": {"type": "content_block_delta", "index": 0,
                           "delta": {"type": "text_delta", "text": piece}}})
            if i == 0:
                wait_gate()
        full = "".join(pieces)
        out({"type": "assistant", "session_id": session_id, "message": {
            "role": "assistant", "content": [{"type": "text", "text": full}]}})
        out({"type": "result", "subtype": "success", "is_error": False,
             "session_id": session_id, "result": full, "pid": os.getpid(),
             "permission_denials": denials})


if __name__ == "__main__":
    main()
