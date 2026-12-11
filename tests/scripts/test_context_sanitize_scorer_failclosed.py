"""Auditoría 2026-12-11 (P2): normalize.py no puede degradar el scorer en silencio.

Antes, un fallo al cargar homoglyph-detect.py caía a un scorer inline con otras
ponderaciones (𝐀𝐀𝐀: 90 el principal, 20 el inline). Ahora el fallo es bloqueante.
"""
from __future__ import annotations

import importlib.util
import shutil
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "scripts" / "context-sanitize"
MATH = "\U0001D400\U0001D400\U0001D400"


def _load(path: Path):
    spec = importlib.util.spec_from_file_location("normalize_under_test", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_math_letters_score_with_main_scorer():
    mod = _load(SRC / "normalize.py")
    assert mod.normalize(MATH)["homoglyph_score"] >= 50


def test_scorer_load_failure_is_blocking(tmp_path):
    shutil.copy(SRC / "normalize.py", tmp_path / "normalize.py")  # sin homoglyph-detect.py
    mod = _load(tmp_path / "normalize.py")
    with pytest.raises(Exception):
        mod.normalize(MATH)


def test_no_second_scorer_implementation():
    text = (SRC / "normalize.py").read_text(encoding="utf-8")
    assert "_score_inline" not in text
