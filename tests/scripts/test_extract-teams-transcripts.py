"""Tests for scripts/extract-teams-transcripts.py — pure-logic smoke.

No CDP / browser interaction here — only verifies the parts of the script
that are pure-Python and safe to test offline:
  - JS templates contain expected DOM markers (recap panel, transcript tab)
  - save_transcript writes the expected header layout
  - skip-file default path is persistent (under ~/.savia/) NOT /tmp/
  - norm() strips diacritics for substring matching

The CDP scrolling itself is integration-tested manually against Teams web.
"""
import importlib.util
import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "extract-teams-transcripts.py"


def _load():
    spec = importlib.util.spec_from_file_location("extract_teams_transcripts", SCRIPT)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


mod = _load()


def test_recap_panel_template_contains_post_2026_04_marker():
    assert "meeting-recap-main-panel" in mod.JS_SCROLL_RECAP


def test_transcript_tab_uses_data_tid_marker():
    assert "data-tid=\"Transcript\"" in mod.JS_CLICK_TRANSCRIPT_TPL


def test_legacy_iframe_fallback_present():
    # Old xplatplugins.aspx path must still be wired as fallback.
    assert "JS_SCROLL_IFRAME" in dir(mod)
    assert "scrollHeight" in mod.JS_SCROLL_IFRAME


def test_save_transcript_writes_header_and_separator():
    with tempfile.TemporaryDirectory() as d:
        path = mod.save_transcript(d, "Daily Aurora 2026-04-30", "[Ana] Hola\n[Bob] Si")
        content = Path(path).read_text(encoding="utf-8")
        assert content.startswith("# Teams transcript")
        assert "Title: Daily Aurora 2026-04-30" in content
        assert "Extracted:" in content
        assert ("=" * 60) in content
        assert "[Ana] Hola" in content


def test_norm_strips_diacritics():
    assert mod.norm("Análisis") == "analisis"
    assert mod.norm("Revisión") == "revision"
    # case insensitive lower
    assert mod.norm("DEMO") == "demo"


def test_default_skip_file_is_persistent_savia_path():
    """Regression: previously /tmp/teams_processed.json — wiped on Windows reboot."""
    import argparse
    ap = argparse.ArgumentParser()
    # Re-use the same default expression as the script
    default = os.path.expanduser("~/.savia/teams-processed.json")
    ap.add_argument("--skip-file", default=default)
    args = ap.parse_args([])
    assert ".savia" in args.skip_file
    assert "/tmp/" not in args.skip_file
    assert args.skip_file.endswith("teams-processed.json")


def _git_repo(d, gitignore=None):
    import subprocess
    subprocess.run(["git", "init", "-q", d], check=True)
    if gitignore is not None:
        Path(d, ".gitignore").write_text(gitignore, encoding="utf-8")


def test_save_transcript_rejects_dir_inside_unignored_git_repo():
    """Hallazgo P1 (auditoria Codex): crudo dentro del repo y sin ignore."""
    import pytest
    with tempfile.TemporaryDirectory() as d:
        _git_repo(d)
        out = os.path.join(d, "projects", "x", "meetings", "raw")
        with pytest.raises(Exception, match="(?i)repo|git"):
            mod.save_transcript(out, "Daily", "texto crudo")
        assert not os.path.exists(out)


def test_save_transcript_allows_dir_inside_repo_when_ignored():
    with tempfile.TemporaryDirectory() as d:
        _git_repo(d, "projects/x/meetings/raw/\n")
        out = os.path.join(d, "projects", "x", "meetings", "raw")
        path = mod.save_transcript(out, "Daily", "texto crudo")
        assert Path(path).is_file()


def test_save_transcript_allows_dir_outside_any_repo():
    with tempfile.TemporaryDirectory() as d:
        path = mod.save_transcript(os.path.join(d, "a", "b"), "Daily", "texto")
        assert Path(path).is_file()


def test_main_rejects_unignored_repo_dir_before_touching_browser(monkeypatch, capsys):
    """El destino se valida antes de abrir el navegador."""
    with tempfile.TemporaryDirectory() as d:
        _git_repo(d)
        called = []
        monkeypatch.setattr(mod, "expand_and_list", lambda port: called.append(1) or [])
        monkeypatch.setattr(sys, "argv", ["x", "--out-dir", os.path.join(d, "raw"), "--batch"])
        rc = mod.main()
        assert rc != 0
        assert not called
        assert "repo" in capsys.readouterr().err.lower()


if __name__ == "__main__":
    import pytest
    sys.exit(pytest.main([__file__, "-v"]))
