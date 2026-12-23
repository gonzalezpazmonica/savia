"""Adversarial cross-CLI checks for autonomy scope and Codex --add-dir.

All filesystem fixtures are created under the task's dedicated cache directory.
Run with: python3 tests/codex/test_dual_cli_autonomia_codex.py
"""
from __future__ import annotations

import sys
import subprocess
import threading
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch


REPO_ROOT = Path(__file__).resolve().parents[2]
CACHE_ROOT = Path(tempfile.mkdtemp(prefix="codex-tdd-dual-cli-autonomia-"))
sys.path.insert(0, str(REPO_ROOT / "scripts" / "dual-cli"))

from autonomy import AutonomyPolicy  # noqa: E402
from codex_executor import CodexAdapter, _add_dir_allowed  # noqa: E402


class DualCliAutonomiaCodexTests(unittest.TestCase):
    def temporary_root(self):
        temporary = tempfile.TemporaryDirectory(
            prefix="case-", dir=str(CACHE_ROOT)
        )
        self.addCleanup(temporary.cleanup)
        return Path(temporary.name)

    def autonomy_decision(self, path):
        policy = AutonomyPolicy(allowed=("src/*",), forbidden=())
        return policy.decide("edit", path=path)

    def executor_job(self, workdir, run_dir):
        return SimpleNamespace(workdir=str(workdir), run_dir=str(run_dir))

    def precheck(self, job):
        adapter = CodexAdapter.__new__(CodexAdapter)
        adapter._jobs = {"input": job}
        adapter._binary = "/bin/true"
        adapter._capabilities = ["exec.run"]
        adapter._lock = threading.Lock()
        adapter._cancelled = set()
        adapter._seen = set()
        request = {
            "external_effect_intent": False,
            "capability_id": "exec.run",
            "required_capabilities": [],
            "input_ref": "input",
            "request_id": "adversarial-case",
        }
        return adapter._precheck(request)

    def test_parent_traversal_cannot_match_an_allowed_wildcard(self):
        result = self.autonomy_decision("src/../../secrets/x")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")
        self.assertTrue(result["human_gate"])

    def test_uppercase_traversal_variant_still_requires_human(self):
        result = self.autonomy_decision("SRC/../secrets/x")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_repeated_separator_cannot_hide_parent_traversal(self):
        result = self.autonomy_decision("src//../../secrets/x")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_absolute_scope_path_requires_human(self):
        result = self.autonomy_decision("/src/file.py")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_nul_scope_path_requires_human(self):
        result = self.autonomy_decision("src/file.py\0/../../secrets")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_backslash_scope_path_requires_human(self):
        result = self.autonomy_decision(r"src\..\secrets\x")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_windows_drive_scope_path_requires_human(self):
        result = self.autonomy_decision("X:/src/file.py")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_dot_segments_and_repeated_separators_normalize_inside_scope(self):
        result = self.autonomy_decision("./src//module/./file.py")
        self.assertEqual(result["decision"], "PROCEED")
        self.assertFalse(result["human_gate"])

    def test_unicode_confusable_scope_name_does_not_match_ascii_allowlist(self):
        # The second character is Cyrillic small es, visually similar to ASCII c.
        result = self.autonomy_decision("sr\u0441/file.py")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_unicode_confusable_parent_segment_requires_human(self):
        # Fullwidth full stop looks like '.', but downstream normalization may differ.
        result = self.autonomy_decision("src/\uff0e\uff0e/secrets/x")
        self.assertEqual(result["decision"], "NEEDS_HUMAN")

    def test_codex_add_dir_allows_only_worktree_run_dir_and_common_dir(self):
        job = self.executor_job(REPO_ROOT, CACHE_ROOT)
        common_dir = Path(
            subprocess.run(
                ["git", "-C", str(REPO_ROOT), "rev-parse", "--path-format=absolute", "--git-common-dir"],
                check=True,
                capture_output=True,
                text=True,
            ).stdout.strip()
        )

        self.assertTrue(_add_dir_allowed(str(REPO_ROOT), job))
        self.assertTrue(_add_dir_allowed(str(CACHE_ROOT), job))
        self.assertTrue(_add_dir_allowed(str(common_dir), job))

    def test_codex_add_dir_rejects_ssh_and_parent_of_worktree(self):
        job = self.executor_job(REPO_ROOT, CACHE_ROOT)

        self.assertFalse(_add_dir_allowed(str(Path.home() / ".ssh"), job))
        self.assertFalse(_add_dir_allowed(str(REPO_ROOT.parent), job))

    def test_codex_preflight_blocks_outside_add_dir_before_launch(self):
        job = SimpleNamespace(
            prompt="inspect only", workdir=str(REPO_ROOT), run_dir=str(CACHE_ROOT),
            model="gpt-5-codex", effort="medium",
            add_dirs=(str(Path.home() / ".ssh"),), espera_efecto=False,
        )

        self.assertEqual(self.precheck(job), "UNSAFE_ARGUMENT")

    def test_codex_add_dir_rejects_symlink_intermediate_that_escapes(self):
        root = self.temporary_root()
        run_dir = root / "run"
        run_dir.mkdir()
        outside = root / "outside"
        outside.mkdir()
        link = root / "jump"
        link.symlink_to(outside, target_is_directory=True)
        job = self.executor_job(REPO_ROOT, run_dir)

        self.assertFalse(_add_dir_allowed(str(link / "child"), job))

    def test_codex_add_dir_rejects_repeated_separator_outside_worktree(self):
        outside = REPO_ROOT.parent
        job = self.executor_job(REPO_ROOT, CACHE_ROOT)

        self.assertFalse(_add_dir_allowed(str(outside) + "//", job))

    def test_codex_add_dir_rejects_symlink_resolution_loop(self):
        root = self.temporary_root()
        run_dir = root / "run"
        run_dir.mkdir()
        loop_a, loop_b = root / "loop-a", root / "loop-b"
        loop_a.symlink_to(loop_b)
        loop_b.symlink_to(loop_a)
        job = self.executor_job(REPO_ROOT, CACHE_ROOT)

        self.assertFalse(_add_dir_allowed(str(loop_a), job))

    def test_codex_add_dir_rejects_resolution_io_error(self):
        run_dir = CACHE_ROOT
        outside = Path("/codex-tdd-dual-cli-autonomia-io-error")
        job = self.executor_job(REPO_ROOT, run_dir)
        original_resolve = Path.resolve

        def fail_for_target(path, *args, **kwargs):
            if path == outside:
                raise OSError("simulated EIO")
            return original_resolve(path, *args, **kwargs)

        with patch.object(Path, "resolve", fail_for_target):
            self.assertFalse(_add_dir_allowed(str(outside), job))

    def test_codex_add_dir_rejects_parent_traversal_even_if_resolution_lands_inside(self):
        job = self.executor_job(REPO_ROOT, CACHE_ROOT)
        candidate = str(REPO_ROOT / "src" / ".." / "scripts")

        self.assertFalse(_add_dir_allowed(candidate, job))


if __name__ == "__main__":
    unittest.main(verbosity=2)
