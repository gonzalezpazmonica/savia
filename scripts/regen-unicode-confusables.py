#!/usr/bin/env python3
"""regen-unicode-confusables.py — regenera la tabla UTS #39 (confusables.txt).

Descarga la tabla oficial de caracteres confusables de Unicode (UTS #39) a
scripts/data/unicode-confusables/ y escribe/verifica sus metadatos (versión de Unicode,
URL de origen, licencia y SHA-256). NO se ejecuta en CI ni en el arranque: la
tabla va versionada en el repo y el detector (scripts/router-mode-classifier.py)
la lee en local, sin red.

Uso:
  python3 scripts/regen-unicode-confusables.py
      Descarga la versión fijada en confusables.meta.json y verifica que su
      SHA-256 coincide con el fijado. No toca nada si coincide; falla si no.
  python3 scripts/regen-unicode-confusables.py --version 17.0.0 --accept-new
      Primera carga o actualización: descarga esa versión, calcula su hash y
      reescribe tabla + metadatos. El diff resultante lo revisa una persona.
  python3 scripts/regen-unicode-confusables.py --version latest --accept-new
      Igual con la última publicada (se registra la versión que declare el fichero).

Códigos de salida: 0 ok · 1 fallo de red o de hash · 2 uso incorrecto.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import re
import sys
import tempfile
import urllib.request
from pathlib import Path

DATA_DIR = Path(__file__).resolve().parents[1] / "scripts" / "data" / "unicode-confusables"
TABLE = DATA_DIR / "confusables.txt"
META = DATA_DIR / "confusables.meta.json"
URL_TEMPLATE = "https://www.unicode.org/Public/security/{version}/confusables.txt"
LICENSE_NAME = "Unicode License v3"
LICENSE_URL = "https://www.unicode.org/license.txt"
TIMEOUT_S = 60


def _version_of(raw: bytes) -> str:
    """Versión de Unicode declarada en la cabecera (p. ej. '# Version: 16.0.0')."""
    head = raw[:4096].decode("utf-8", "replace")
    m = re.search(r"#\s*Version:\s*([0-9]+(?:\.[0-9]+)*)", head)
    if m:
        return m.group(1)
    m = re.search(r"Unicode(?:®)?\s+(?:Security|Version)?\s*([0-9]+\.[0-9]+(?:\.[0-9]+)?)", head)
    return m.group(1) if m else "unknown"


def _fetch(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "regen-unicode-confusables"})
    with urllib.request.urlopen(req, timeout=TIMEOUT_S) as resp:  # noqa: S310 (https fijo)
        return resp.read()


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--version", help="versión de Unicode a descargar (p. ej. 17.0.0, o 'latest')")
    ap.add_argument("--accept-new", action="store_true",
                    help="aceptar un hash nuevo y reescribir tabla y metadatos")
    args = ap.parse_args(argv)

    pinned = json.loads(META.read_text(encoding="utf-8")) if META.is_file() else None
    version = args.version or (pinned or {}).get("unicode_version")
    if not version or version == "unknown":
        print("error: sin metadatos previos; indica --version y --accept-new", file=sys.stderr)
        return 2
    if pinned is None and not args.accept_new:
        print("error: primera carga; usa --accept-new para fijar el hash", file=sys.stderr)
        return 2

    url = URL_TEMPLATE.format(version=version)
    try:
        raw = _fetch(url)
    except OSError as exc:
        print(f"error: descarga fallida de {url}: {exc}", file=sys.stderr)
        return 1
    digest = hashlib.sha256(raw).hexdigest()
    if not re.search(rb"(?m)^[0-9A-F]{4,6} ;", raw):
        print("error: el fichero descargado no parece confusables.txt", file=sys.stderr)
        return 1

    if pinned and digest == pinned.get("sha256") and not args.version:
        print(f"ok: {url} coincide con el hash fijado ({digest})")
        return 0
    if not args.accept_new:
        print(f"error: hash distinto al fijado.\n  fijado:     {(pinned or {}).get('sha256')}\n"
              f"  descargado: {digest}\n  Revisa el cambio y repite con --accept-new.", file=sys.stderr)
        return 1

    meta = {
        "file": TABLE.name,
        "unicode_version": _version_of(raw) if version == "latest" else version,
        "source_url": url,
        "license": LICENSE_NAME,
        "license_url": LICENSE_URL,
        "sha256": digest,
        "bytes": len(raw),
        "retrieved": datetime.date.today().isoformat(),
    }
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=DATA_DIR) as tmp:
        staged = Path(tmp) / TABLE.name
        staged.write_bytes(raw)
        staged.replace(TABLE)
    META.write_text(json.dumps(meta, indent=2, ensure_ascii=True) + "\n", encoding="utf-8")
    print(f"escrito: {TABLE} ({len(raw)} bytes, sha256 {digest}, Unicode {meta['unicode_version']})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
