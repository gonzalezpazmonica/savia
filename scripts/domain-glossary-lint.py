#!/usr/bin/env python3
"""Strict linter for SaviaDomains glossaries (Markdown with yaml/tsv blocks)."""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import re
import sys
from pathlib import Path
from typing import Any


GLOSSARY_KEYS = {
    "id",
    "prefLabel",
    "altLabel",
    "definition",
    "broader",
    "scopeNote",
    "status",
}
STATUS_KEYS = {"state", "person", "date"}
SSSOM_HEADER = ("subject_id", "predicate_id", "object_id", "justification")
_FENCE = re.compile(r"^(`{3,}|~{3,})(.*)$")
PREDICATES = {"skos:exactMatch", "skos:closeMatch", "skos:broadMatch"}


class LintError(ValueError):
    """Invalid or unsupported glossary input."""


def _unique_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    """object_pairs_hook: YAML 1.2 exige claves únicas; json se quedaría con la última."""
    result: dict[str, Any] = {}
    for key, value in pairs:
        if key in result:
            raise LintError(f"clave duplicada: {key}")
        result[key] = value
    return result


def _nonempty_string(value: Any, field: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise LintError(f"{field} debe ser una cadena no vacía")
    if value != value.strip():
        raise LintError(f"{field} no puede tener espacios exteriores")
    return value


def _read_block(path: Path, lang: str) -> list[tuple[int, str]]:
    """Return the lines (with 1-based file number) of the single ```lang block."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeError) as exc:
        raise LintError(f"no se pudo leer {path.name}: {exc}") from exc
    blocks: list[list[tuple[int, str]]] = []
    current: list[tuple[int, str]] | None = None
    other: str | None = None  # valla ajena abierta: su contenido no cuenta
    for number, line in enumerate(lines, start=1):
        text = line.rstrip()
        if other is not None:
            fence = _FENCE.match(text)
            if fence and fence.group(2) == "" and fence.group(1)[0] == other[0] \
                    and len(fence.group(1)) >= len(other):
                other = None
        elif current is None:
            if text == f"```{lang}":
                current = []
            elif (fence := _FENCE.match(text)) is not None:
                other = fence.group(1)
        elif text == "```":
            blocks.append(current)
            current = None
        else:
            current.append((number, line))
    if current is not None:
        raise LintError(f"{path.name}: bloque ```{lang} sin cerrar")
    if other is not None:
        raise LintError(f"{path.name}: valla {other} sin cerrar")
    if len(blocks) != 1:
        raise LintError(f"{path.name}: se esperaba exactamente un bloque ```{lang}, hay {len(blocks)}")
    return blocks[0]


def load_glossary(path: Path) -> list[dict[str, Any]]:
    """Read the ```yaml block: `terms:` plus one JSON object per row.

    JSON objects are valid YAML 1.2 flow collections. Restricting the profile
    lets the linter use only the stdlib and reject ambiguous YAML.
    """
    lines = _read_block(path, "yaml")
    if not lines or lines[0][1] != "terms:":
        raise LintError("la primera línea del bloque yaml debe ser exactamente 'terms:'")

    entries: list[dict[str, Any]] = []
    for number, line in lines[1:]:
        if not line:
            continue
        if not line.startswith("  - "):
            raise LintError(f"línea {number}: formato YAML no admitido")
        try:
            item = json.loads(line[4:], object_pairs_hook=_unique_keys)
        except json.JSONDecodeError as exc:
            raise LintError(f"línea {number}: objeto YAML/JSON inválido: {exc.msg}") from exc
        except LintError as exc:
            raise LintError(f"línea {number}: {exc}") from exc
        if not isinstance(item, dict):
            raise LintError(f"línea {number}: cada entrada debe ser un objeto")
        entries.append(item)
    if not entries:
        raise LintError("el glosario debe contener al menos una entrada")
    return entries


def validate_entries(
    entries: list[dict[str, Any]], certifiers: frozenset[str] = frozenset()
) -> None:
    """Validate glossary entries.

    `certified` exige que status.person esté, tal cual, en `certifiers` (lista
    positiva de personas certificadoras). Sin lista, ningún término es certified.
    """
    if not entries:
        raise LintError("el glosario debe contener al menos una entrada")
    by_id: dict[str, dict[str, Any]] = {}
    for index, entry in enumerate(entries, start=1):
        where = f"entrada {index}"
        missing = GLOSSARY_KEYS - entry.keys()
        extra = entry.keys() - GLOSSARY_KEYS
        if missing:
            raise LintError(f"{where}: faltan claves obligatorias: {', '.join(sorted(missing))}")
        if extra:
            raise LintError(f"{where}: claves no admitidas: {', '.join(sorted(extra))}")

        term_id = _nonempty_string(entry["id"], f"{where}.id")
        if term_id in by_id:
            raise LintError(f"id duplicado: {term_id}")
        by_id[term_id] = entry
        for field in ("prefLabel", "definition", "scopeNote"):
            _nonempty_string(entry[field], f"{where}.{field}")
        if not isinstance(entry["altLabel"], list):
            raise LintError(f"{where}.altLabel debe ser una lista")
        labels = [_nonempty_string(value, f"{where}.altLabel") for value in entry["altLabel"]]
        if len(labels) != len(set(labels)):
            raise LintError(f"{where}.altLabel contiene duplicados")
        if entry["broader"] is not None:
            _nonempty_string(entry["broader"], f"{where}.broader")

        status = entry["status"]
        if not isinstance(status, dict) or status.keys() != STATUS_KEYS:
            raise LintError(f"{where}.status debe contener state, person y date")
        if not isinstance(status["state"], str) or status["state"] not in {"draft", "certified"}:
            raise LintError(f"{where}.status.state debe ser draft o certified")
        person = _nonempty_string(status["person"], f"{where}.status.person")
        if status["state"] == "certified" and person not in certifiers:
            raise LintError(
                f"{where}: {person} no está entre las certificadoras autorizadas;"
                " no puede figurar como certified"
            )
        date_text = _nonempty_string(status["date"], f"{where}.status.date")
        try:
            parsed_date = dt.date.fromisoformat(date_text)
        except ValueError as exc:
            raise LintError(f"{where}.status.date debe ser AAAA-MM-DD") from exc
        if parsed_date.isoformat() != date_text:
            raise LintError(f"{where}.status.date debe ser AAAA-MM-DD")

    for term_id, entry in by_id.items():
        parent = entry["broader"]
        if parent is not None and parent not in by_id:
            raise LintError(f"{term_id}.broader apunta a una entrada inexistente: {parent}")

    # Recorrido iterativo de tres estados (cada término tiene un solo broader):
    # detecta autobucles y ciclos largos sin depender de la pila de Python.
    state: dict[str, int] = {}
    for start in by_id:
        path: list[str] = []
        current: str | None = start
        while current is not None and state.get(current, 0) != 2:
            if state.get(current, 0) == 1:
                raise LintError(f"ciclo en broader que incluye {current}")
            state[current] = 1
            path.append(current)
            current = by_id[current]["broader"]
        for term_id in path:
            state[term_id] = 2


def validate_sssom(path: Path) -> list[tuple[int, list[str]]]:
    """Validate the ```tsv block and return its data rows with file line numbers."""
    seen: set[tuple[str, str, str]] = set()
    pairs: set[tuple[str, str]] = set()
    try:
        rows = _read_block(path, "tsv")
        # QUOTE_NONE: un registro por línea, así el número es siempre el del fichero.
        parsed = [
            (number, next(csv.reader([text], delimiter="\t", quoting=csv.QUOTE_NONE, strict=True), []))
            for number, text in rows
        ]
        header = parsed[0][1] if parsed else None
        if tuple(header or ()) != SSSOM_HEADER:
            raise LintError("cabecera SSSOM esperada: " + "\t".join(SSSOM_HEADER))
        for number, row in parsed[1:]:
            if len(row) != len(SSSOM_HEADER):
                raise LintError(f"SSSOM línea {number}: se esperaban cuatro columnas")
            for column, value in zip(SSSOM_HEADER, row):
                _nonempty_string(value, f"SSSOM línea {number}.{column}")
            if row[1] not in PREDICATES:
                raise LintError(f"SSSOM línea {number}: predicate_id no permitido: {row[1]}")
            triple = (row[0], row[1], row[2])
            if triple in seen:
                raise LintError(f"SSSOM línea {number}: mapeo duplicado: {' '.join(triple)}")
            seen.add(triple)
            # Un predicado por par: exactMatch es disjunto de broadMatch (SKOS S46)
            # y exactMatch+closeMatch es redundante; elegir uno obliga a decidir.
            pair = (row[0], row[2])
            if pair in pairs:
                raise LintError(f"SSSOM línea {number}: ya hay un mapeo para {row[0]} {row[2]}")
            pairs.add(pair)
    except csv.Error as exc:
        raise LintError(f"no se pudo leer SSSOM: {exc}") from exc
    return parsed[1:]


def lint(glossary: Path, mappings: Path, certifiers: frozenset[str] = frozenset()) -> None:
    entries = load_glossary(glossary)
    validate_entries(entries, certifiers)
    ids = {entry["id"] for entry in entries}
    for number, row in validate_sssom(mappings):
        if row[0] not in ids:
            raise LintError(f"SSSOM línea {number}: subject_id no existe en el glosario: {row[0]}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("glossary", type=Path, help="glosario .md con bloque yaml")
    parser.add_argument("mappings", type=Path, help="correspondencias .md con bloque tsv")
    parser.add_argument(
        "--certifier",
        action="append",
        default=[],
        help="persona autorizada a certificar (repetible); sin ninguna, certified falla",
    )
    args = parser.parse_args()
    try:
        lint(args.glossary, args.mappings, frozenset(args.certifier))
    except LintError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1
    print("OK: glosario y correspondencias válidos")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
