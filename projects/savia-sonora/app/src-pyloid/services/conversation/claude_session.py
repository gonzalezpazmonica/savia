"""Sesión persistente de Claude Code en stream-json (SE-537 D2, slice S1).

Un solo proceso `claude -p --input-format stream-json --output-format
stream-json` vive mientras dura la conversación; cada turno es una línea JSON
en su stdin. Así se conserva la identidad de la sesión y no se paga el
arranque en cada turno (diferencia con ZeroClaw, que lanzaba un proceso por
turno).

Reglas que este módulo garantiza:

- El directorio de trabajo se configura: sin `workspace_dir` válido no hay
  sesión. Nunca se adivina.
- Los permisos de herramientas NUNCA se aprueban desde aquí. Una denegación
  de `-p` o una petición `can_use_tool` se publica como `permission-needed`
  con el texto fijo «Necesito tu permiso en la terminal.» y, si la CLI
  espera respuesta, se le contesta `deny`.
- Si el proceso muere, el turno en curso termina con error y se publica
  `session-offline`. El siguiente turno reinicia el proceso (con `--resume`
  para mantener la sesión) hasta `max_restarts` veces seguidas sin un turno
  correcto: como mucho 1 + `max_restarts` arranques (el primero no es un
  reinicio); después se rinde sin bucle.

Eventos (`emit(name, payload)`): turn-started, text-delta, tool-running,
turn-finished, permission-needed, session-offline, execution-cancel-requested,
execution-cancelled.

Cancelar (S3, D4): `interrupt()` escribe en stdin un `control_request`
interrupt. Medido: la CLI confirma en ~10 ms, cierra el turno con un `result`
`error_during_execution` y el proceso sigue vivo con la misma sesión. Nunca se
mata el proceso para cancelar.

Formato ajustado a la medición de Claude Code 2.1.330 en Linux
(docs/evidence/se537/s0-medicion-stream-json.md): `--permission-mode manual`
con `--permission-prompts none` rechaza al momento sin colgarse;
`system/permission_denied` informa del rechazo; `system/api_retry` es la señal
temprana de «sin red» (el `result` tarda ~176 s); un `result` con
`is_error: true` no es una respuesta aunque su `subtype` sea `success`.

Estado: probado solo con una sesión falsa (tests/fixtures/). El arranque contra
la CLI real en el Mac está pendiente (SE-537, riesgo «Mac sin probar»).
"""

from __future__ import annotations

import json
import os
import subprocess
import threading
from collections import deque
from pathlib import Path
from typing import Callable, Optional

from services.logger import get_logger

log = get_logger("conversation")

PERMISSION_TEXT = "Necesito tu permiso en la terminal."
# D5: frase fija de «sin red». Va en el payload de todo session-offline; la voz
# (S2) la dirá en local si Kokoro está disponible. Sin red no se inventa nada.
OFFLINE_TEXT = "Ahora no puedo pensar: no hay conexión con mi sesión"
DENY_MESSAGE = (
    "Sonora no concede permisos por voz. La persona debe aprobarlo en la terminal."
)

Emit = Callable[[str, Optional[dict]], None]


def build_claude_command(
    claude_bin: str = "claude", resume_session_id: Optional[str] = None
) -> list[str]:
    """Orden de la sesión persistente. Sin ningún modo que salte permisos.

    `manual` + `--permission-prompts none`: lo que pide permiso se rechaza al
    instante y la sesión no espera una respuesta que nadie va a dar."""
    cmd = [
        claude_bin,
        "-p",
        "--input-format",
        "stream-json",
        "--output-format",
        "stream-json",
        "--include-partial-messages",
        "--verbose",
        "--permission-mode",
        "manual",
        "--permission-prompts",
        "none",
    ]
    if resume_session_id:
        cmd += ["--resume", resume_session_id]
    return cmd


def _user_message(text: str) -> dict:
    return {
        "type": "user",
        "message": {"role": "user", "content": [{"type": "text", "text": text}]},
    }


def _tool_result_text(block: dict) -> str:
    content = block.get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return " ".join(
            c.get("text", "") for c in content if isinstance(c, dict)
        )
    return ""


def _is_permission_denial(block: dict) -> bool:
    if block.get("type") != "tool_result" or not block.get("is_error"):
        return False
    text = _tool_result_text(block).lower()
    return "requested permission" in text or "permission to use" in text


class ClaudeSession:
    def __init__(
        self,
        *,
        workspace_dir,
        emit: Emit,
        command: Optional[list[str]] = None,
        claude_bin: str = "claude",
        max_restarts: int = 3,
        env: Optional[dict] = None,
    ):
        if not workspace_dir or not str(workspace_dir).strip():
            raise ValueError("workspace_dir sin configurar: la sesión no lo adivina")
        ws = Path(workspace_dir).expanduser()
        if not ws.is_dir():
            raise ValueError(f"workspace_dir no existe: {ws}")
        self.workspace_dir = ws
        self._emit_cb = emit
        self._base_command = list(command) if command else build_claude_command(claude_bin)
        self._max_restarts = max(0, int(max_restarts))
        self._env = env

        self._lock = threading.RLock()
        self._proc: Optional[subprocess.Popen] = None
        self._reader: Optional[threading.Thread] = None
        self._stopping = False
        self._session_id: Optional[str] = None
        self._turn_seq = 0
        self._active: deque[int] = deque()
        self._buffer: list[str] = []
        self._deltas_since_assistant = 0
        self._tools: dict[str, str] = {}
        self._permission_seen: set[str] = set()
        self._offline_signalled = False
        self._starts = 0
        self._starts_since_success = 0
        self._interrupt_seq = 0
        self._cancelled: set[int] = set()

    # ----------------------------------------------------------- public API

    @property
    def pid(self) -> Optional[int]:
        with self._lock:
            return self._proc.pid if self._proc else None

    @property
    def starts(self) -> int:
        return self._starts

    @property
    def session_id(self) -> Optional[str]:
        return self._session_id

    def is_alive(self) -> bool:
        with self._lock:
            return self._proc is not None and self._proc.poll() is None

    def send_turn(self, text: str) -> bool:
        """Envía `text` como un turno. False si no hay sesión o no hay texto."""
        text = (text or "").strip()
        if not text:
            return False
        with self._lock:
            if self._stopping:
                return False
            if not self.is_alive() and not self._start():
                return False
            self._turn_seq += 1
            turn_id = self._turn_seq
            self._active.append(turn_id)
            self._emit("turn-started", {"turn_id": turn_id})
            if not self._write(_user_message(text)):
                self._active.remove(turn_id)
                self._emit("turn-finished", {
                    "turn_id": turn_id, "text": "", "is_error": True,
                    "reason": "no he podido enviar el turno a la sesión",
                })
                return False
        return True

    def interrupt(self) -> bool:
        """Interrumpe el turno en curso por stdin sin matar el proceso.

        False (y ningún evento) si no hay turno en curso o no se pudo escribir.
        El turno termina con `turn-finished` (`cancelled: True`) seguido de
        `execution-cancelled` cuando la CLI lo cierra."""
        with self._lock:
            turn_id = self._current_turn()
            if turn_id is None or not self.is_alive():
                return False
            self._interrupt_seq += 1
            request_id = f"sonora-interrupt-{self._interrupt_seq}"
            if not self._write({
                "type": "control_request",
                "request_id": request_id,
                "request": {"subtype": "interrupt"},
            }):
                return False
            self._cancelled.add(turn_id)
            self._emit("execution-cancel-requested", {"turn_id": turn_id})
        return True

    def stop(self) -> None:
        with self._lock:
            self._stopping = True
            proc = self._proc
        if proc is None:
            return
        try:
            if proc.stdin:
                proc.stdin.close()
        except OSError:
            pass
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()
        if self._reader and self._reader is not threading.current_thread():
            self._reader.join(timeout=2)

    # -------------------------------------------------------------- process

    def _start(self) -> bool:
        if self._starts_since_success > self._max_restarts:
            self._emit("session-offline", {
                "reason": "la sesión se ha caído varias veces seguidas; no reintento",
            })
            return False
        cmd = list(self._base_command)
        if self._session_id and "--resume" not in cmd:
            cmd += ["--resume", self._session_id]
        self._starts += 1
        self._starts_since_success += 1
        try:
            proc = subprocess.Popen(
                cmd,
                cwd=str(self.workspace_dir),
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
                encoding="utf-8",
                bufsize=1,
                env=self._env if self._env is not None else os.environ.copy(),
            )
        except OSError as exc:
            log.warning("no puedo arrancar la sesión de Claude", error=str(exc))
            self._emit("session-offline", {"reason": f"no puedo arrancar la sesión: {exc}"})
            return False
        self._proc = proc
        self._buffer = []
        self._deltas_since_assistant = 0
        log.info("sesión de Claude arrancada", pid=proc.pid, cwd=str(self.workspace_dir))
        threading.Thread(target=self._drain_stderr, args=(proc,), daemon=True).start()
        self._reader = threading.Thread(target=self._read_loop, args=(proc,), daemon=True)
        self._reader.start()
        return True

    def _write(self, obj: dict) -> bool:
        proc = self._proc
        if proc is None or proc.stdin is None:
            return False
        try:
            proc.stdin.write(json.dumps(obj, ensure_ascii=False) + "\n")
            proc.stdin.flush()
            return True
        except (OSError, ValueError) as exc:
            log.warning("escritura a la sesión fallida", error=str(exc))
            return False

    def _drain_stderr(self, proc: subprocess.Popen) -> None:
        try:
            for line in proc.stderr:
                log.debug("claude stderr", line=line.rstrip()[:300])
        except (OSError, ValueError):
            pass

    def _read_loop(self, proc: subprocess.Popen) -> None:
        try:
            for line in proc.stdout:
                line = line.strip()
                if not line:
                    continue
                try:
                    msg = json.loads(line)
                except json.JSONDecodeError:
                    log.debug("línea no JSON de la sesión", line=line[:200])
                    continue
                if isinstance(msg, dict):
                    with self._lock:
                        self._handle(msg)
        except (OSError, ValueError):
            pass
        rc = proc.wait()
        with self._lock:
            if self._proc is not proc:
                return
            self._proc = None
            pending = list(self._active)
            self._active.clear()
            text = "".join(self._buffer)
            self._buffer = []
            stopping = self._stopping
        for turn_id in pending:
            cancelled = turn_id in self._cancelled
            self._cancelled.discard(turn_id)
            self._emit("turn-finished", {
                "turn_id": turn_id, "text": text, "is_error": True,
                "reason": "la sesión terminó a mitad de turno",
                "cancelled": cancelled,
            })
            if cancelled:
                self._emit("execution-cancelled", {"turn_id": turn_id})
            text = ""
        if not stopping:
            log.warning("la sesión de Claude ha terminado", returncode=rc)
            self._emit("session-offline", {"reason": f"la sesión terminó (código {rc})"})

    # ------------------------------------------------------------- messages

    def _current_turn(self) -> Optional[int]:
        return self._active[0] if self._active else None

    def _handle(self, msg: dict) -> None:
        kind = msg.get("type")
        if kind == "system":
            if msg.get("session_id"):
                self._session_id = msg["session_id"]
            subtype = msg.get("subtype")
            if subtype == "permission_denied":
                self._permission_needed(
                    msg.get("tool_use_id") or msg.get("tool_name") or "?",
                    msg.get("tool_name") or "herramienta",
                )
            elif subtype == "api_retry" and not self._offline_signalled:
                # Sin red la CLI reintenta ~3 min; se avisa al primer reintento.
                self._offline_signalled = True
                self._emit("session-offline", {
                    "turn_id": self._current_turn(),
                    "reason": "no hay conexión con la sesión (la CLI está reintentando)",
                    "retrying": True,
                })
        elif kind == "stream_event":
            self._handle_stream_event(msg.get("event") or {})
        elif kind == "assistant":
            self._handle_assistant(msg.get("message") or {})
        elif kind == "user":
            self._handle_tool_results(msg.get("message") or {})
        elif kind == "control_request":
            self._handle_control_request(msg)
        elif kind == "result":
            self._handle_result(msg)

    def _handle_stream_event(self, event: dict) -> None:
        if event.get("type") != "content_block_delta":
            return
        delta = event.get("delta") or {}
        if delta.get("type") != "text_delta" or not delta.get("text"):
            return
        self._buffer.append(delta["text"])
        self._deltas_since_assistant += 1
        self._emit("text-delta", {"turn_id": self._current_turn(), "text": delta["text"]})

    def _handle_assistant(self, message: dict) -> None:
        streamed = self._deltas_since_assistant > 0
        self._deltas_since_assistant = 0
        for block in message.get("content") or []:
            if not isinstance(block, dict):
                continue
            if block.get("type") == "text" and block.get("text") and not streamed:
                # Sin mensajes parciales: el bloque completo cuenta como una parte.
                self._buffer.append(block["text"])
                self._emit("text-delta", {"turn_id": self._current_turn(), "text": block["text"]})
            elif block.get("type") == "tool_use":
                name = block.get("name") or "herramienta"
                if block.get("id"):
                    self._tools[block["id"]] = name
                self._emit("tool-running", {"turn_id": self._current_turn(), "name": name})

    def _handle_tool_results(self, message: dict) -> None:
        content = message.get("content")
        if not isinstance(content, list):
            return
        for block in content:
            if isinstance(block, dict) and _is_permission_denial(block):
                tool_id = block.get("tool_use_id") or ""
                self._permission_needed(tool_id, self._tools.get(tool_id, "herramienta"))

    def _handle_control_request(self, msg: dict) -> None:
        request = msg.get("request") or {}
        request_id = msg.get("request_id")
        if request.get("subtype") == "can_use_tool":
            self._permission_needed(
                request.get("tool_use_id") or f"control:{request_id}",
                request.get("tool_name") or "herramienta",
            )
            self._write({
                "type": "control_response",
                "response": {
                    "subtype": "success",
                    "request_id": request_id,
                    "response": {"behavior": "deny", "message": DENY_MESSAGE},
                },
            })
        else:
            self._write({
                "type": "control_response",
                "response": {
                    "subtype": "error",
                    "request_id": request_id,
                    "error": "Sonora no atiende esta petición de control",
                },
            })

    def _permission_needed(self, key: str, tool: str) -> None:
        if key in self._permission_seen:
            return
        self._permission_seen.add(key)
        self._emit("permission-needed", {
            "turn_id": self._current_turn(), "tool": tool, "text": PERMISSION_TEXT,
        })

    def _handle_result(self, msg: dict) -> None:
        for denial in msg.get("permission_denials") or []:
            if isinstance(denial, dict):
                self._permission_needed(
                    denial.get("tool_use_id") or denial.get("tool_name") or "?",
                    denial.get("tool_name") or "herramienta",
                )
        if msg.get("session_id"):
            self._session_id = msg["session_id"]
        turn_id = self._active.popleft() if self._active else None
        is_error = bool(msg.get("is_error")) or msg.get("subtype") not in (None, "success")
        result_text = msg.get("result") if isinstance(msg.get("result"), str) else None
        payload_extra = {}
        if is_error:
            # Un error de API no es una respuesta: el texto es solo lo que la
            # sesión llegó a escribir; el error va aparte.
            text = "".join(self._buffer)
            payload_extra["error"] = result_text or msg.get("subtype") or "error"
        else:
            text = result_text if result_text is not None else "".join(self._buffer)
        self._buffer = []
        self._deltas_since_assistant = 0
        self._tools.clear()
        self._permission_seen.clear()
        self._offline_signalled = False
        if not is_error:
            self._starts_since_success = 0
        cancelled = turn_id is not None and turn_id in self._cancelled
        if cancelled:
            self._cancelled.discard(turn_id)
            is_error = True
            payload_extra.pop("error", None)
        self._emit("turn-finished", {
            "turn_id": turn_id, "text": text, "is_error": is_error,
            "cancelled": cancelled, **payload_extra,
        })
        if cancelled:
            self._emit("execution-cancelled", {"turn_id": turn_id})

    def _emit(self, name: str, payload: Optional[dict]) -> None:
        if name == "session-offline":
            payload = {"text": OFFLINE_TEXT, **(payload or {})}
        try:
            self._emit_cb(name, payload)
        except Exception:
            log.exception("emisor de eventos de conversación falló", event=name)
