"""Tests for scripts/router-mode-classifier.py — SPEC-163 Slice 3.

Covers:
- query intent → mode1
- action intent → mode2
- has_code_change=true → always mode2
- estimated_tokens > 5000 → mode2
- confidence in [0, 1]
- output has all required fields
- shadow mode always returns exit 0 (via subprocess)
- multiple workspace intents correctly classified
- conservative default: ambiguous intent → mode2
"""
from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "router-mode-classifier.py"


def _load_module():
    spec = importlib.util.spec_from_file_location("router_mode_classifier", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


@pytest.fixture(scope="module")
def clf():
    return _load_module()


# ─── helper ──────────────────────────────────────────────────────────────────

def _run(payload: dict) -> dict:
    """Invoke classifier as subprocess, return parsed output."""
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
    )
    return json.loads(result.stdout.strip())


# ─── Test 1: query intent → mode1 ────────────────────────────────────────────

def test_query_intent_estado_returns_mode1(clf):
    out = clf.classify({"intent": "ver estado del sprint", "command": "", "has_code_change": False, "estimated_tokens": 100})
    assert out["mode"] == "mode1"


def test_query_intent_listar_returns_mode1(clf):
    out = clf.classify({"intent": "listar todos los items del backlog", "command": "", "has_code_change": False, "estimated_tokens": 200})
    assert out["mode"] == "mode1"


def test_query_intent_show_returns_mode1(clf):
    out = clf.classify({"intent": "show current sprint status", "command": "", "has_code_change": False, "estimated_tokens": 50})
    assert out["mode"] == "mode1"


def test_query_intent_cuantos_returns_mode1(clf):
    out = clf.classify({"intent": "cuántos PBIs quedan en el sprint?", "command": "", "has_code_change": False, "estimated_tokens": 80})
    assert out["mode"] == "mode1"


# ─── Test 2: action intent → mode2 ───────────────────────────────────────────

def test_action_intent_implementar_returns_mode2(clf):
    out = clf.classify({"intent": "implementar nuevo endpoint en la API", "command": "", "has_code_change": False, "estimated_tokens": 300})
    assert out["mode"] == "mode2"


def test_action_intent_commit_returns_mode2(clf):
    out = clf.classify({"intent": "hacer commit con los cambios", "command": "", "has_code_change": False, "estimated_tokens": 150})
    assert out["mode"] == "mode2"


def test_action_intent_crear_returns_mode2(clf):
    out = clf.classify({"intent": "crear una nueva spec para el módulo de autenticación", "command": "", "has_code_change": False, "estimated_tokens": 400})
    assert out["mode"] == "mode2"


def test_action_intent_modificar_returns_mode2(clf):
    out = clf.classify({"intent": "modificar la clase UserService", "command": "", "has_code_change": False, "estimated_tokens": 200})
    assert out["mode"] == "mode2"


# ─── Test 3: has_code_change=true → always mode2 ─────────────────────────────

def test_has_code_change_true_forces_mode2(clf):
    out = clf.classify({"intent": "ver estado del sprint", "command": "sprint-status", "has_code_change": True, "estimated_tokens": 100})
    assert out["mode"] == "mode2"
    assert out["confidence"] == 1.0


def test_has_code_change_overrides_query_intent(clf):
    out = clf.classify({"intent": "listar items", "command": "", "has_code_change": True, "estimated_tokens": 50})
    assert out["mode"] == "mode2"
    assert out["confidence"] == 1.0


def test_has_code_change_overrides_mode1_command(clf):
    out = clf.classify({"intent": "status", "command": "sprint-status", "has_code_change": True, "estimated_tokens": 100})
    assert out["mode"] == "mode2"


# ─── Test 4: estimated_tokens > 5000 → mode2 ─────────────────────────────────

def test_tokens_over_threshold_returns_mode2(clf):
    out = clf.classify({"intent": "ver estado", "command": "sprint-status", "has_code_change": False, "estimated_tokens": 5001})
    assert out["mode"] == "mode2"


def test_tokens_at_threshold_not_mode2(clf):
    # Exactly 5000 should NOT trigger the > 5000 rule
    out = clf.classify({"intent": "ver estado del sprint", "command": "sprint-status", "has_code_change": False, "estimated_tokens": 5000})
    # Should fall through to command tier (mode1 from frontmatter)
    assert out["mode"] == "mode1"


def test_tokens_way_over_threshold(clf):
    out = clf.classify({"intent": "listar items", "command": "", "has_code_change": False, "estimated_tokens": 20000})
    assert out["mode"] == "mode2"


# ─── Test 5: confidence in [0, 1] ────────────────────────────────────────────

@pytest.mark.parametrize("payload", [
    {"intent": "ver estado", "command": "", "has_code_change": False, "estimated_tokens": 100},
    {"intent": "implementar endpoint", "command": "", "has_code_change": True, "estimated_tokens": 300},
    {"intent": "algo completamente ambiguo xyz", "command": "", "has_code_change": False, "estimated_tokens": 0},
    {"intent": "commit push merge", "command": "", "has_code_change": False, "estimated_tokens": 200},
])
def test_confidence_in_range(clf, payload):
    out = clf.classify(payload)
    assert 0.0 <= out["confidence"] <= 1.0, f"confidence={out['confidence']} out of [0,1]"


# ─── Test 6: output has all required fields ───────────────────────────────────

def test_output_has_required_fields(clf):
    out = clf.classify({"intent": "ver sprint", "command": "sprint-status", "has_code_change": False, "estimated_tokens": 100})
    assert "mode" in out
    assert "confidence" in out
    assert "reason" in out
    assert "complexity_tier" in out


def test_mode_is_valid_value(clf):
    out = clf.classify({"intent": "ver estado", "command": "", "has_code_change": False, "estimated_tokens": 100})
    assert out["mode"] in ("mode1", "mode2")


def test_complexity_tier_is_valid_value(clf):
    out = clf.classify({"intent": "ver estado", "command": "", "has_code_change": False, "estimated_tokens": 100})
    assert out["complexity_tier"] in ("mode1", "mode2", "auto")


# ─── Test 7: shadow mode subprocess always exits 0 ───────────────────────────

def test_subprocess_exit_0_normal_input():
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input=json.dumps({"intent": "ver estado del sprint", "command": "sprint-status", "has_code_change": False, "estimated_tokens": 100}),
        capture_output=True,
        text=True,
    )
    assert result.returncode == 0


def test_subprocess_exit_1_invalid_json_but_produces_output():
    """Invalid JSON → exit 1 but still emits conservative mode2 output."""
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input="{not valid json!!!}",
        capture_output=True,
        text=True,
    )
    # Exit 1 on invalid JSON (documented), but output is still valid JSON mode2
    assert result.returncode == 1
    out = json.loads(result.stdout.strip())
    assert out["mode"] == "mode2"


def test_subprocess_empty_input_exits_0():
    result = subprocess.run(
        [sys.executable, str(SCRIPT)],
        input="{}",
        capture_output=True,
        text=True,
    )
    assert result.returncode == 0


# ─── Test 8: workspace intents correctly classified ──────────────────────────

@pytest.mark.parametrize("intent,expected_mode", [
    ("estado del sprint actual", "mode1"),
    ("cuántos story points quedan", "mode1"),
    ("show board status", "mode1"),
    ("ver mi foco del día", "mode1"),
    ("implementar SPEC-163 router", "mode2"),
    ("crear pull request para la feature", "mode2"),
    ("modificar el hook de seguridad", "mode2"),
    ("hacer merge de la rama feature", "mode2"),
])
def test_workspace_intents_classification(clf, intent, expected_mode):
    out = clf.classify({"intent": intent, "command": "", "has_code_change": False, "estimated_tokens": 200})
    assert out["mode"] == expected_mode, (
        f"intent='{intent}' expected {expected_mode}, got {out['mode']} (reason: {out['reason']})"
    )


# ─── Test 9: known commands classify correctly ───────────────────────────────

@pytest.mark.parametrize("command,expected_mode", [
    ("sprint-status", "mode1"),
    ("my-sprint", "mode1"),
    ("my-focus", "mode1"),
    ("board-flow", "mode1"),
    ("daily-routine", "mode1"),
    ("savia-live", "mode1"),
    ("help", "mode1"),
    ("savia-shield", "mode2"),
])
def test_known_commands_classification(clf, command, expected_mode):
    out = clf.classify({"intent": "generic task", "command": command, "has_code_change": False, "estimated_tokens": 200})
    assert out["mode"] == expected_mode, (
        f"command='{command}' expected {expected_mode}, got {out['mode']} (reason: {out['reason']})"
    )


# ─── Test 10: conservative default for ambiguous intent ──────────────────────

def test_ambiguous_intent_defaults_to_mode2(clf):
    out = clf.classify({"intent": "xyzzy gibberish token foobar", "command": "", "has_code_change": False, "estimated_tokens": 100})
    assert out["mode"] == "mode2"


def test_empty_intent_defaults_to_mode2(clf):
    out = clf.classify({"intent": "", "command": "", "has_code_change": False, "estimated_tokens": 0})
    assert out["mode"] == "mode2"


def test_reason_is_non_empty_string(clf):
    out = clf.classify({"intent": "", "command": "", "has_code_change": False, "estimated_tokens": 0})
    assert isinstance(out["reason"], str)
    assert len(out["reason"]) > 0


# ─── Unicode confusables (auditoría Codex P1): fallo cerrado → mode2 ─────────

def _intent_mode(clf, intent):
    return clf.classify({"intent": intent, "command": "", "has_code_change": False, "estimated_tokens": 0})["mode"]


@pytest.mark.parametrize(
    "intent",
    [
        "show status and d\u0435ploy to production now",   # \u0435 cirílica
        "show status and deplo\u03bfy to production now",  # \u03bf griega
        "show status and cr\u0435ate the report",           # \u0435 cirílica en create
        "show status and \u0441ommit the change",           # \u0441 cirílica en commit
        "show status and d\u0435\u0440loy now",             # mezcla cirílica en deploy
        "show status and \uff44eploy now",                  # d fullwidth
    ],
)
def test_unicode_confusable_action_is_mode2(clf, intent):
    assert _intent_mode(clf, intent) == "mode2"


# Todo literal invisible, combinante o confusable de esta sección va como escape
# \uXXXX (también los comentarios), para que se vea en revisión y no dispare el guard.
@pytest.mark.parametrize(
    "intent",
    [
        "show status and \u0422\u0415\u0405\u0422",   # TEST en cirílico mayúscula
        "show status and \u03a4\u0395\u0405\u03a4",   # griega + cirílica mayúscula
        "show status and \u0421REATE the report",      # \u0421 cirílica mayúscula (mezcla)
        "show status and \u0421\u041e\u041c\u041c\u0406\u0422",  # solo mayúsculas no latinas
    ],
)
def test_unicode_uppercase_confusable_is_mode2(clf, intent):
    assert _intent_mode(clf, intent) == "mode2"


@pytest.mark.parametrize(
    "intent",
    [
        "show status and deplóy now",      # ó
        "show status and rémove it",       # é
        "show status and réfactor",        # é
        "show status and \u1e0beploy now",      # \u1e0b precompuesta
        "show status and d\u0307eploy now",     # d + punto combinante
        "show status and deploy\u0307 now",     # marca combinante sin forma compuesta
    ],
)
def test_latin_diacritic_action_is_mode2(clf, intent):
    assert _intent_mode(clf, intent) == "mode2"


def test_greek_omicron_deploy_exact_case_is_mode2(clf):
    # depl\u03bfy con \u03bf griega (U+03BF) en lugar de la o latina, mismo largo que "deploy"
    assert _intent_mode(clf, "show status and depl\u03bfy now") == "mode2"


@pytest.mark.parametrize(
    "intent",
    [
        "show status and de\u200dploy now",     # ZWJ
        "show status and dep\u200bloy now",     # ZWSP
        "show status and de\xadploy now",     # guion blando
    ],
)
def test_invisible_chars_inside_action_word_is_mode2(clf, intent):
    assert _intent_mode(clf, intent) == "mode2"


def test_legit_accented_query_with_state_stays_mode1(clf):
    assert _intent_mode(clf, "muéstrame el año y el estado") == "mode1"


def test_ascii_deploy_is_still_mode2(clf):
    assert _intent_mode(clf, "show status and deploy to production now") == "mode2"


@pytest.mark.parametrize("intent", ["show status", "muéstrame el año", "dame el resumen del sprint"])
def test_legit_readonly_text_stays_mode1(clf, intent):
    assert _intent_mode(clf, intent) == "mode1"


# Marcas combinantes de cualquier bloque (categorias Mn, Mc, Me): se filtran por
# clase, no por rango, para que ninguna parta la palabra.
@pytest.mark.parametrize(
    "intent",
    [
        "show status and de\ufe0fploy now",     # VS16 (Mn)
        "show status and dep\u20dbloy now",     # U+20DB (Me, marcas para simbolos)
        "show status and dep\u1dc0loy now",     # U+1DC0 (Mn, suplemento de diacriticos)
        "show status and de\u0903ploy now",     # U+0903 (Mc)
    ],
)
def test_any_combining_mark_inside_action_word_is_mode2(clf, intent):
    assert _intent_mode(clf, intent) == "mode2"


@pytest.mark.parametrize(
    "intent",
    ["show status du café", "show \u0441\u0442\u0430\u0442\u0443\u0441", "muéstrame el año"],
)
def test_legit_mixed_text_stays_mode1(clf, intent):
    assert _intent_mode(clf, intent) == "mode1"
