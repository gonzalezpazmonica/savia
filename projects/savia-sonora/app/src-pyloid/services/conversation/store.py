"""ConversationStore — la conversación se guarda en local (SE-537 D7).

Una carpeta por conversación (una por arranque de la app) bajo
`~/.savia/transcriptor/conversaciones/YYYY-MM-DD-HH-MM/`, igual que las
reuniones:

* `conversacion.md`: lo que dijo la persona y lo que respondió Savia, en orden;
* `meta.json`: `started_at`, `turns`, `audio_saved` y `digested` (el mismo
  gancho que usan las reuniones para que Savia detecte contenido nuevo);
* `turno-NNN.wav`: solo si la persona activa «Guardar el audio de las
  conversaciones» en Ajustes. Por defecto no se guarda.

Tratamiento N3: carpetas 0700 y ficheros 0600, nunca en un repo. Nada de lo
que se guarda aquí se envía a la sesión de Claude: ni el texto acumulado ni el
audio ni sus rutas. Hasta el primer turno no se crea nada en disco.
"""

from __future__ import annotations

import json
import os
import threading
import wave
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

import numpy as np

_DIR_MODE = 0o700
_FILE_MODE = 0o600


def _now() -> datetime:
    return datetime.now(timezone.utc)


class ConversationStore:
    def __init__(self, root: Path) -> None:
        self.root = Path(root)
        self._folder: Optional[Path] = None
        self._turns = 0
        self._audio_saved = False
        self._started_at: Optional[str] = None
        self._lock = threading.Lock()

    @property
    def folder(self) -> Optional[Path]:
        return self._folder

    # -- API -----------------------------------------------------------------

    def add_user(self, text: str) -> None:
        """Lo que la persona dijo en un turno (ya transcrito)."""
        text = (text or "").strip()
        if not text:
            return
        with self._lock:
            self._ensure_folder()
            self._turns += 1
            self._append(f"**Tú:** {text}\n\n")
            self._write_meta()

    def on_session_event(self, name: str, payload: Optional[dict] = None) -> None:
        """Guarda las respuestas: turn-finished y la frase fija sin red."""
        payload = payload or {}
        if name == "turn-finished":
            text = (payload.get("text") or "").strip()
            if payload.get("cancelled"):
                note = " (trabajo parado)"
            elif payload.get("is_error"):
                reason = payload.get("error") or payload.get("reason") or "error"
                note = f" (sin respuesta: {reason})"
            else:
                note = ""
            line = f"**Savia:** {text}{note}\n\n"
        elif name == "session-offline":
            line = f"**Savia:** {(payload.get('text') or '').strip()} (sin conexión)\n\n"
        else:
            return
        with self._lock:
            if self._folder is None:
                return  # nada que responder: aún no hubo turno
            self._append(line)

    def save_audio(self, audio: np.ndarray, *, sample_rate: int, channels: int) -> Path:
        """Escribe el audio del turno actual. Solo se llama si la persona lo activó."""
        samples = np.asarray(audio).reshape(-1)
        if np.issubdtype(samples.dtype, np.floating):
            pcm = (np.clip(samples, -1.0, 1.0) * 32767).astype(np.int16)
        else:
            pcm = np.clip(samples, -32768, 32767).astype(np.int16)
        with self._lock:
            self._ensure_folder()
            path = self._folder / f"turno-{max(self._turns, 1):03d}.wav"
            tmp = path.with_suffix(".wav.tmp")
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, _FILE_MODE)
            with os.fdopen(fd, "wb") as fh, wave.open(fh, "wb") as wf:
                wf.setnchannels(channels)
                wf.setsampwidth(2)
                wf.setframerate(sample_rate)
                wf.writeframes(pcm.tobytes())
            tmp.replace(path)
            os.chmod(path, _FILE_MODE)
            self._audio_saved = True
            self._write_meta()
            return path

    # -- disco ---------------------------------------------------------------

    def _ensure_folder(self) -> None:
        if self._folder is not None:
            return
        self.root.mkdir(parents=True, exist_ok=True)
        os.chmod(self.root, _DIR_MODE)
        started = _now()
        ts = started.strftime("%Y-%m-%d-%H-%M")
        folder = self.root / ts
        suffix = 2
        while folder.exists():
            folder = self.root / f"{ts}-{suffix}"
            suffix += 1
        folder.mkdir(mode=_DIR_MODE)
        os.chmod(folder, _DIR_MODE)
        self._folder = folder
        self._started_at = started.isoformat()
        self._write_file("conversacion.md", "# Conversación con Savia\n\n", mode="w")

    def _append(self, text: str) -> None:
        self._write_file("conversacion.md", text, mode="a")

    def _write_meta(self) -> None:
        meta = {
            "started_at": self._started_at,
            "turns": self._turns,
            "audio_saved": self._audio_saved,
            "digested": False,
        }
        self._write_file("meta.json", json.dumps(meta, indent=2, ensure_ascii=False), mode="w")

    def _write_file(self, name: str, text: str, *, mode: str) -> None:
        path = self._folder / name
        flags = os.O_WRONLY | os.O_CREAT | (os.O_APPEND if mode == "a" else os.O_TRUNC)
        fd = os.open(path, flags, _FILE_MODE)
        with os.fdopen(fd, mode, encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(path, _FILE_MODE)
