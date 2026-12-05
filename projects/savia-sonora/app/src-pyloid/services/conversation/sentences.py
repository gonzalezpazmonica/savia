"""Streaming sentence splitter for text that arrives in pieces (SE-537 D3).

Reuses the workspace splitter `scripts/lib/sentence-splitter.py` (SE-075),
the shared TTS layer owned by Savia Sonora, so dictation-era chunking and
conversation chunking agree on abbreviations. A sentence is released only
when its terminator is followed by whitespace; the tail waits for more text
or for `flush()` at the end of the turn.

The splitter is found via `SAVIA_SENTENCE_SPLITTER` or by walking up from
this file to the repo's `scripts/lib/`. If it cannot be found (a packaged
build without the workspace) a minimal regex split is used instead.
"""

from __future__ import annotations

import importlib.util
import os
import re
from pathlib import Path

_SPLITTER = None


def _load_splitter():
    global _SPLITTER
    if _SPLITTER is not None:
        return _SPLITTER or None
    candidates = []
    if os.environ.get("SAVIA_SENTENCE_SPLITTER"):
        candidates.append(Path(os.environ["SAVIA_SENTENCE_SPLITTER"]))
    for parent in Path(__file__).resolve().parents:
        candidates.append(parent / "scripts" / "lib" / "sentence-splitter.py")
    for path in candidates:
        if path.is_file():
            spec = importlib.util.spec_from_file_location("savia_sentence_splitter", path)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            _SPLITTER = module
            return module
    _SPLITTER = False
    return None


_BOUNDARY = re.compile(r"[\.!\?…]\s+")


class SentenceStream:
    def __init__(self, max_chars: int = 600):
        self.max_chars = max_chars
        self._buffer = ""

    def feed(self, delta: str) -> list[str]:
        self._buffer += delta
        splitter = _load_splitter()
        protected = (
            splitter._protect_abbreviations(self._buffer, splitter.SPANISH_ABBREV)
            if splitter
            else self._buffer
        )
        # The placeholder replaces "." one-for-one, so indices line up.
        end = None
        for match in _BOUNDARY.finditer(protected):
            end = match.end()
        if end is None:
            return []
        complete, self._buffer = self._buffer[:end], self._buffer[end:]
        return self._chunk(complete)

    def flush(self) -> list[str]:
        rest, self._buffer = self._buffer, ""
        return self._chunk(rest) if rest.strip() else []

    def reset(self) -> None:
        self._buffer = ""

    def _chunk(self, text: str) -> list[str]:
        splitter = _load_splitter()
        if splitter:
            return splitter.chunk(text, self.max_chars)
        parts = [p.strip() for p in re.split(r"(?<=[\.!\?…])\s+", text) if p.strip()]
        return [p[i:i + self.max_chars] for p in parts for i in range(0, len(p), self.max_chars)]
