#!/usr/bin/env python3
"""kg-export-filter.py — copia filtrada del KG para exportar (política fail-closed).

Uso: kg-export-filter.py SRC DST

Política: sólo se exportan las tablas entities y relations; de entities, las filas
sin project_id (grafo del workspace) o cuyo project_id esté en KG_EXPORT_PROJECTS
(lista separada por comas, vacía por defecto). Las relaciones que tocan una entidad
excluida se descartan. Si el KG no es SQLite íntegro o no tiene entities.project_id
(no se puede clasificar) sale con código 3 y no escribe DST.
"""
import os
import sqlite3
import sys

KEEP_TABLES = {"entities", "relations"}


def fail(msg: str) -> None:
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(3)


def main() -> None:
    if len(sys.argv) != 3:
        print("uso: kg-export-filter.py SRC DST", file=sys.stderr)
        sys.exit(2)
    src, dst = sys.argv[1], sys.argv[2]
    allowed = [p.strip() for p in os.environ.get("KG_EXPORT_PROJECTS", "").split(",") if p.strip()]
    try:
        s = sqlite3.connect(f"file:{src}?mode=ro", uri=True)
        if s.execute("PRAGMA quick_check").fetchone()[0] != "ok":
            fail("KG no íntegro (quick_check)")
        cols = [r[1] for r in s.execute("PRAGMA table_info(entities)")]
        if "project_id" not in cols:
            fail("entities.project_id ausente: no se puede clasificar el KG")
        if os.path.exists(dst):
            os.remove(dst)
        d = sqlite3.connect(dst)
        s.backup(d)
        s.close()
        d.execute("PRAGMA secure_delete=ON")
        marks = ",".join("?" * len(allowed))
        cond = f"project_id IS NOT NULL AND project_id NOT IN ({marks})" if allowed else "project_id IS NOT NULL"
        excl = f"SELECT id FROM entities WHERE {cond}"
        has_rel = d.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='relations'").fetchone()
        if has_rel:
            d.execute(f"DELETE FROM relations WHERE entity_a IN ({excl}) OR entity_b IN ({excl})", allowed + allowed)
        d.execute(f"DELETE FROM entities WHERE {cond}", allowed)
        for (name,) in d.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall():
            if name not in KEEP_TABLES and not name.startswith("sqlite_"):
                d.execute(f'DROP TABLE "{name}"')
        d.commit()
        d.execute("VACUUM")
        d.close()
    except sqlite3.Error as e:
        if os.path.exists(dst):
            os.remove(dst)
        fail(f"SQLite: {e}")


if __name__ == "__main__":
    main()
