"""Shim mínimo de ``pickledb``.

``pyloid.store`` hace ``from pickledb import PickleDB`` al importar pyloid, pero
solo usa la clase dentro de ``Pyloid.store()``. Sonora no la llama. El
``pickledb`` real arrastra ``orjson``, con avisos OSV sin versión corregida
(GHSA-8w9h-qcf8-jg86, GHSA-xx49-6mph-j9xm, GHSA-x24x-6cph-g679). Este módulo
cubre el import y falla de forma explícita si alguien usa el almacén.
"""


class PickleDB:
    def __init__(self, *args, **kwargs):
        raise RuntimeError(
            "Pyloid.store() no está disponible en Sonora: pickledb se sustituyó "
            "por un shim sin almacenamiento (vendor/pickledb-shim) para quitar "
            "orjson. Usa el almacenamiento propio de Sonora (SQLite)."
        )
