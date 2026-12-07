#!/usr/bin/env python3
"""Tests de git-guard-shellparse.py (HOLD de Codex, PR #1775 r3). La tabla completa, contra los tres enlaces
(.claude, .opencode y el puerto TS), esta en tests/hooks/test-block-force-push-tokenizer.bats."""
import importlib.util
import os
import unittest

_spec = importlib.util.spec_from_file_location("ggs", os.path.join(os.path.dirname(__file__), "git-guard-shellparse.py"))
ggs = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ggs)

BLOCK = [
    "echo \"git -c user.name='x y' push --force origin feature\" | sh",
    'git -C "/ruta con espacios" push -f',
    "bash -c \"git -c a='b c' push origin +HEAD:main\"",
    "eval 'git push --force'",
    "eval 'git' 'push' '-f'",
    "g'i't push -f",
    "git push origin 'x",
    "git -c a='b c' push origin HEAD:main",
]
PASS = [
    "git push origin HEAD:agent/x",
    "git push -u origin agent/x",
    "git -c core.x=y push origin agent/x",
    "echo \"git -c user.name='x y' push --force origin feature\"",
    "git commit -m \"don't push\"",
]


class ShellParse(unittest.TestCase):
    def test_block(self):
        for c in BLOCK:
            self.assertIsNotNone(ggs.analyze(c), c)

    def test_pass(self):
        for c in PASS:
            self.assertIsNone(ggs.analyze(c), c)

    def test_depth_limit_fails_closed(self):
        c = "git push -f"
        for _ in range(ggs.MAX_DEPTH + 2):
            c = "bash -c " + "'" + c.replace("'", "'\\''") + "'"
        self.assertIsNotNone(ggs.analyze(c))


if __name__ == "__main__":
    unittest.main()
