"""An empty draft must still validate its patterns."""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/anti-adulation/lexical-strip.py"


class EmptyDraftPatterns(unittest.TestCase):
    def test_missing_and_invalid_patterns(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "patterns.json"
            for kind in ("missing", "invalid"):
                with self.subTest(kind=kind):
                    if kind == "invalid":
                        path.write_text("{invalid", encoding="utf-8")
                    result = subprocess.run(
                        [sys.executable, str(SCRIPT), "--draft", "", "--patterns", str(path), "--json"],
                        capture_output=True, text=True, check=False,
                    )
                    self.assertEqual(result.returncode, 3)
                    self.assertEqual(result.stdout, "")
