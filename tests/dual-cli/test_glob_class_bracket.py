"""Contra-evaluación de la PR #1782 (P2 bloqueante): monotonía respecto a main.

En main una clase con `]` justo tras `[` (o `[!`, `[^`) es una clase vacía: re.error y INVALID_EVENT, el gate
deniega. La PR la había leído como fnmatch (`]` literal) y `find . -name '[]x]ooks' -delete` pasaba. Aquí manda la
monotonía: esas clases vuelven a fallar cerrado, nunca más laxas que main.
"""
import os
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/dual-cli"))
import gates
import shell_targets
from protocol import ProtocolError

PATTERNS = ["[]x]ooks", "[]h]ooks", "[!]x]ooks", "[!]h]ooks", "[^]x]ooks", "[^]h]ooks", "[]!]ooks", "[]^]ooks",
            "[]", "[!]", "[^]", "hooks[]", "[]]"]


class GlobClassBracketTest(unittest.TestCase):
    def test_leading_bracket_class_is_refused_as_in_main(self):
        for p in PATTERNS:
            with self.assertRaises(ProtocolError, msg=p) as ctx:
                shell_targets._rx(p)
            self.assertEqual(str(ctx.exception), "INVALID_EVENT", p)

    def test_find_delete_with_leading_bracket_denies(self):
        with tempfile.TemporaryDirectory() as root:
            os.mkdir(os.path.join(root, "hooks"))
            for p in PATTERNS:
                with self.assertRaises(ProtocolError, msg=p):
                    shell_targets.protected_target(f"find . -name '{p}' -delete", root, root, ["hooks"])

    def test_ordinary_classes_still_match(self):
        rx = shell_targets._rx
        self.assertTrue(rx("[h]ooks").fullmatch("hooks"))
        self.assertTrue(rx("[!x]ooks").fullmatch("hooks"))
        self.assertFalse(rx("[!h]ooks").fullmatch("hooks"))
        self.assertTrue(rx("[a-h]ooks").fullmatch("hooks"))

    def test_no_gate_path_has_brackets(self):
        for gate in gates.PROTECTED_PATHS:
            self.assertNotRegex(gate, r"[][]")


if __name__ == "__main__":
    unittest.main()
