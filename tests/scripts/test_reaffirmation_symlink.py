"""Reaffirmation records must not follow a log symlink outside output."""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/criterion-simulation/reaffirmation-log.py"


class ReaffirmationSymlink(unittest.TestCase):
    def test_external_target_is_not_modified(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            log = root / "output/criterion-simulation/reaffirmations.jsonl"
            log.parent.mkdir(parents=True)
            target = root / "outside"
            target.write_text("sentinel\n", encoding="utf-8")
            log.symlink_to(target)
            env = dict(os.environ, CLAUDE_PROJECT_DIR=str(root), SAVIA_CS_REAFFIRMATION_LOG=str(log))
            subprocess.run([sys.executable, str(SCRIPT), "reaffirm", "--task", "T", "--reason", "a sufficiently long reason"], env=env, capture_output=True, check=False)
            self.assertEqual(target.read_text(encoding="utf-8"), "sentinel\n")
