"""Tests del núcleo Python del guard de subagentes de solo lectura (SE-146, .claude/hooks/lib/subagent_ro_guard.py).

El contrato del hook completo (payload, registro, sesión principal) lo cubre tests/hooks/test-subagent-readonly-guard.bats;
aquí, el análisis de cabeceras de agente y de órdenes de Bash, y que la lista de solo lectura salga de las cabeceras reales.
"""
from __future__ import annotations

import importlib.util
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / ".claude/hooks/lib"))
SPEC = importlib.util.spec_from_file_location("subagent_ro_guard", ROOT / ".claude/hooks/lib/subagent_ro_guard.py")
g = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(g)
AGENTS = ROOT / ".claude/agents"


def header(tmp: Path, name: str, body: str) -> str:
    (tmp / f"{name}.md").write_text(f"---\nname: {name}\n{body}\n---\ncuerpo\n", encoding="utf-8")
    return str(tmp)


class HeaderForms(unittest.TestCase):
    def test_inline_block_map_and_string_forms(self):
        with tempfile.TemporaryDirectory() as d:
            tmp = Path(d)
            header(tmp, "a", "tools: [Read, Glob]")
            header(tmp, "b", "tools:\n  - Read\n  - Grep")
            header(tmp, "c", "tools:\n  read: true\n  bash: false\n  grep: true")
            header(tmp, "d", "tools: Read, Glob, Grep")
            self.assertEqual(g.header_values(str(tmp / "a.md"), "tools"), ["Read", "Glob"])
            self.assertEqual(g.header_values(str(tmp / "b.md"), "tools"), ["Read", "Grep"])
            self.assertEqual(g.header_values(str(tmp / "c.md"), "tools"), ["read", "grep"])
            self.assertEqual(g.header_values(str(tmp / "d.md"), "tools"), ["Read", "Glob", "Grep"])
            self.assertIsNone(g.header_values(str(tmp / "a.md"), "read_only_except"))

    def test_unreadable_header_raises(self):
        with tempfile.TemporaryDirectory() as d:
            tmp = Path(d)
            (tmp / "x.md").write_text("sin cabecera\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                g.header_values(str(tmp / "x.md"), "tools")


class Classification(unittest.TestCase):
    def test_read_only_list_comes_from_real_headers(self):
        ro = {p.stem for p in AGENTS.glob("*.md") if g.classify(p.stem, str(AGENTS))[0] == "ro"}
        self.assertTrue({"security-judge", "concession-judge", "spec-judge"} <= ro, ro)
        self.assertFalse({"dotnet-developer", "court-orchestrator", "code-reviewer"} & ro, ro)

    def test_every_agent_header_is_understood(self):
        for p in sorted(AGENTS.glob("*.md")):
            kind, info = g.classify(p.stem, str(AGENTS))
            self.assertNotEqual(kind, "closed", f"{p.name}: {info}")

    def test_read_only_agents_declare_only_reading_tools(self):
        for p in sorted(AGENTS.glob("*.md")):
            if g.classify(p.stem, str(AGENTS))[0] != "ro":
                continue
            tools = {re.split(r"[(\s]", t, maxsplit=1)[0].lower() for t in g.header_values(str(p), "tools")}
            self.assertLessEqual(tools, g.RO_TOOLS, p.name)


class BashAnalysis(unittest.TestCase):
    def test_writes_are_unsafe(self):
        for cmd in ("echo x > f", "rm f", "git commit -m x", "sh -c 'touch x'", "echo $(touch x)", "sort -o a b",
                    "find . -delete", "FOO=1 cat f", "timeout 5 rm x", "./cat f", "git -c a=b log", "gh pr merge 1"):
            self.assertIsNotNone(g.bash_unsafe(cmd), cmd)

    def test_reads_are_safe(self):
        for cmd in ("cat a", "git log --oneline -5", "grep -rn x src | head", "ls && cat a", "cat a 2>/dev/null",
                    "echo $(git rev-parse HEAD)", "gh pr view 3", "for f in a b; do cat $f; done"):
            self.assertIsNone(g.bash_unsafe(cmd), cmd)

    def test_unparseable_or_empty_is_unsafe(self):
        for cmd in ("", "echo 'sin cerrar", "ls $(("):
            self.assertIsNotNone(g.bash_unsafe(cmd), cmd)


if __name__ == "__main__":
    unittest.main()
