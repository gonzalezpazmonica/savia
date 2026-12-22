"""Shim local de ``pickledb``, sin ``orjson``.

pyloid importa ``pickledb`` al arrancar y el paquete real arrastra ``orjson``,
con avisos OSV sin versión corregida (GHSA-8w9h-qcf8-jg86,
GHSA-xx49-6mph-j9xm, GHSA-x24x-6cph-g679).

Cubre solo lo que ``pyloid.store`` usa de ``PickleDB`` (get, set, remove, all,
purge, save) más ``load``, sin el cual lo ya guardado no se podría leer. Solo
en modo síncrono. Mismo formato en disco: JSON compacto en UTF-8, escrito en
un temporal y renombrado. Contrato: ``test_pickledb_shim.py``.

Diferencias asumidas: ``save`` solo admite tipos JSON (``orjson`` serializaba
además fechas, dataclasses y UUID), y el temporal no es ``<fichero>.tmp``: un
nombre predecible permite plantar ahí un enlace y sobrescribir su destino.
"""

import contextlib
import json
import math
import os
import secrets


def _jsonable(value):
    """Aplica las reglas de ``orjson`` donde ``json`` se comporta distinto."""
    if isinstance(value, dict):
        if not all(isinstance(key, str) for key in value):
            raise TypeError("Dict key must be str")
        return {key: _jsonable(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    if isinstance(value, float):
        return value if math.isfinite(value) else None
    if isinstance(value, int) and not -(2**63) <= value < 2**64:
        raise TypeError("Integer exceeds 64-bit range")
    return value


def _reject_constant(name):
    raise json.JSONDecodeError(f"{name} no es JSON", name, 0)


def _loads(data):
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        raise json.JSONDecodeError("no es UTF-8", "", error.start) from error
    return json.loads(text, parse_constant=_reject_constant)


def _dumps(value):
    text = json.dumps(_jsonable(value), ensure_ascii=False, separators=(",", ":"))
    try:
        return text.encode("utf-8")
    except UnicodeEncodeError as error:
        raise TypeError("str is not valid UTF-8") from error


class PickleDB:
    def __init__(self, location):
        self.location = os.path.expanduser(location)
        self.db = {}

    def load(self):
        data = b""
        if os.path.exists(self.location):
            with open(self.location, "rb") as handle:
                data = handle.read()
        self.db = _loads(data) if data else {}
        return self

    def save(self):
        data = _dumps(self.db)
        temp = f"{self.location}.{secrets.token_hex(8)}.tmp"
        # "x" crea en exclusiva: nunca abre algo existente ni sigue enlaces.
        handle = open(temp, "xb")
        try:
            with handle:
                handle.write(data)
            os.replace(temp, self.location)
        except BaseException:
            with contextlib.suppress(OSError):
                os.unlink(temp)
            raise
        # Resto del nombre antiguo (guardado interrumpido): unlink quita el
        # enlace, no su destino.
        with contextlib.suppress(OSError):
            os.unlink(f"{self.location}.tmp")
        return True

    def set(self, key, value):
        self.db[str(key)] = value
        return True

    def get(self, key, default=None):
        return self.db.get(str(key), default)

    def remove(self, key):
        return self.db.pop(str(key), None) is not None

    def all(self):
        return list(self.db)

    def purge(self):
        self.db.clear()
        return True
