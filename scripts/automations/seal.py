"""SE-460 S1+S2 — sello de aprobacion y revalidacion en cada disparo.

El sello es un HMAC-SHA256 de los campos de SEALED_FIELDS: que se ejecuta, con
que planificacion y con que autoridad. La clave vive fuera de tasks.json.

No cubre todo lo que decide una ejecucion: enabled, next_run y last_run quedan
fuera (se recalculan o cambian en cada guardado). Quien edite tasks.json puede
reactivar o adelantar una tarea ya aprobada sin romper el sello.

Limite declarado: un proceso del mismo usuario que lea la clave puede sellar.
El sello es higiene de vigencia y procedencia, no prueba de aprobacion humana,
y no dice que lo aprobado sea bueno: solo que no ha cambiado.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import secrets
from datetime import datetime, timezone
from pathlib import Path
from typing import Optional

from .models import ScheduledTask
from .store import parse_datetime

DEFAULT_VALID_DAYS = 90
KEY_BYTES = 32
TRUSTED_ORIGINS = ("owner", "agent")

MOTIVE_SEAL = "huella"
MOTIVE_ORIGIN = "origen"
MOTIVE_EXPIRED = "caducada"

SEALED_FIELDS = (
    "id", "instructions", "skill", "agent", "workspace", "schedule",
    "always_allowed_tools", "success_checks", "max_retries",
    "origin", "valid_until", "approved_by",
)


def key_path() -> Path:
    return Path.home() / ".savia" / "automations" / "seal.key"


def _read_key() -> Optional[bytes]:
    """Clave existente y utilizable; None si falta, es corta o no se puede leer."""
    try:
        key = key_path().read_bytes()
    except OSError:
        return None
    return key if len(key) >= KEY_BYTES else None


def _create_key() -> bytes:
    path = key_path()
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        key = _read_key()
        if key is None:
            raise ValueError(f"clave de sello ilegible o corta: {path}")
        return key
    key = secrets.token_bytes(KEY_BYTES)
    with os.fdopen(fd, "wb") as handle:
        handle.write(key)
    return key


def canonical(task: ScheduledTask) -> bytes:
    data = task.to_dict()
    return json.dumps(
        {name: data[name] for name in SEALED_FIELDS},
        sort_keys=True, ensure_ascii=True, separators=(",", ":"),
    ).encode("ascii")


def _mac(key: bytes, task: ScheduledTask) -> str:
    return hmac.new(key, canonical(task), hashlib.sha256).hexdigest()


def approve(task: ScheduledTask, *, approved_by: str, valid_until: str) -> None:
    task.approved_by = approved_by
    task.valid_until = valid_until
    task.approved_hmac = _mac(_create_key(), task)


def revalidate(task: ScheduledTask) -> Optional[str]:
    """None si la tarea puede ejecutarse; si no, el motivo del bloqueo.

    El sello se comprueba primero: origin y valid_until no valen nada sin el.
    """
    key = _read_key()
    stored = task.approved_hmac
    if key is None or not isinstance(stored, str):
        return MOTIVE_SEAL
    if not hmac.compare_digest(_mac(key, task).encode("ascii"), stored.encode("utf-8")):
        return MOTIVE_SEAL
    if task.origin not in TRUSTED_ORIGINS:
        return MOTIVE_ORIGIN
    until = parse_datetime(str(task.valid_until or ""), "UTC")
    if until is None or until <= datetime.now(timezone.utc):
        return MOTIVE_EXPIRED
    return None
