"""Pruebas independientes de SE-146: bypasses de Bash e identidad de subagente."""
from __future__ import annotations

import importlib.util
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CORE = ROOT / ".claude/hooks/lib/subagent_ro_guard.py"
SPEC = importlib.util.spec_from_file_location("subagent_ro_guard_independent", CORE)
assert SPEC and SPEC.loader
guard = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(guard)


class SubagentReadOnlyGuardIndependentTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.agents = self.root / ".claude/agents"
        self.agents.mkdir(parents=True)
        (self.agents / "reader.md").write_text(
            "---\nname: reader\ntools: [Read, Glob, Grep]\n---\n", encoding="utf-8"
        )
        (self.agents / "reviewer-reviewer.md").write_text(
            "---\nname: reviewer-reviewer\ntools: [Read, Glob, Grep, Write]\n"
            "read_only_except: [output/reviews/*.md]\n---\n",
            encoding="utf-8",
        )

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_blocks_indirect_shell_writes(self) -> None:
        commands = (
            "printf x | tee output.txt",
            "printf x > output.txt",
            "sed -i 's/a/b/' input.txt",
            "python -c 'open(\"output.txt\", \"w\").write(\"x\")'",
            "git config user.name worker",
            "install -m 600 source output",
            "cp source output",
            "mv source output",
        )
        for command in commands:
            with self.subTest(command=command):
                self.assertIsNotNone(guard.bash_unsafe(command), command)

    def test_allows_read_only_bash_and_rejects_unparseable_input(self) -> None:
        for command in ("cat notes.md", "git status --short", "rg TODO src"):
            with self.subTest(command=command):
                self.assertIsNone(guard.bash_unsafe(command), command)
        self.assertIsNotNone(guard.bash_unsafe(""))
        self.assertIsNotNone(guard.bash_unsafe("cat notes.md > result.txt"))

    def test_missing_type_with_agent_id_fails_closed(self) -> None:
        reason = guard.decide(
            {"agent_id": "subagent-1", "tool_name": "Edit", "tool_input": {"file_path": "x"}},
            str(self.root), str(self.agents),
        )
        self.assertIsNotNone(reason)
        self.assertIn("no trae tipo", reason or "")

    def test_read_only_agent_cannot_use_any_file_write_tool(self) -> None:
        for tool in ("Write", "Edit", "MultiEdit", "NotebookEdit", "Apply_patch", "patch"):
            with self.subTest(tool=tool):
                reason = guard.decide(
                    {"agent_id": "subagent-1", "agent_type": "reader", "tool_name": tool,
                     "tool_input": {"file_path": "output.md"}},
                    str(self.root), str(self.agents),
                )
                self.assertIsNotNone(reason)

    def test_unknown_type_follows_operator_policy(self) -> None:
        # Política de la operadora (2026-12-05): Claude Code pone agent_type en el aviso del hook y el subagente
        # no puede elegirlo. Un tipo sin fichero (integrados como Explore o Plan, o plugins) pasa como escritor.
        # Un tipo declarado de escritura sigue pudiendo escribir. Esta prueba fija esa frontera para que un cambio
        # de política sea explícito.
        for agent_type in ("invented-worker", "python-developer"):
            with self.subTest(agent_type=agent_type):
                reason = guard.decide(
                    {"agent_id": "subagent-1", "agent_type": agent_type, "tool_name": "Edit",
                     "tool_input": {"file_path": "outside.md"}},
                    str(self.root), str(self.agents),
                )
                self.assertIsNone(reason, f"{agent_type}: la política vigente deja pasar tipos sin fichero")

    def test_reviewer_can_write_only_report_under_workspace(self) -> None:
        allowed = guard.decide(
            {"agent_id": "review-1", "agent_type": "reviewer-reviewer", "tool_name": "Write",
             "cwd": str(self.root), "tool_input": {"file_path": "output/reviews/result.md"}},
            str(self.root), str(self.agents),
        )
        denied = guard.decide(
            {"agent_id": "review-1", "agent_type": "reviewer-reviewer", "tool_name": "Write",
             "cwd": str(self.root), "tool_input": {"file_path": "output/private.md"}},
            str(self.root), str(self.agents),
        )
        escaped = guard.decide(
            {"agent_id": "review-1", "agent_type": "reviewer-reviewer", "tool_name": "Write",
             "cwd": str(self.root), "tool_input": {"file_path": "../outside.md"}},
            str(self.root), str(self.agents),
        )
        self.assertIsNone(allowed)
        self.assertIsNotNone(denied)
        self.assertIsNotNone(escaped)

    def test_main_session_is_not_classified_as_read_only(self) -> None:
        reason = guard.decide(
            {"tool_name": "Edit", "tool_input": {"file_path": "ordinary.md"}},
            str(self.root), str(self.agents),
        )
        self.assertIsNone(reason)


if __name__ == "__main__":
    unittest.main()
