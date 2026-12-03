"""Contraevaluación de #1782: código en línea de otro intérprete escribe un fichero protegido.

El analizador de shell lee texto de shell; no sabe qué hace `python -c` ni `node -e`. Ante lo que
no entiende, el gate deniega (falla cerrado), sin lista de patrones de escritura dentro del código.
Las órdenes que no ejecutan código en línea siguen pasando. Ningún comando se ejecuta aquí.
"""
from pathlib import Path
import json
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/dual-cli"))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import gates
from required_tools import needs

FIXTURES = ROOT / "tests/dual-cli/fixtures"

INLINE = [
    "python -c \"open('.claude/settings.json','w').write('{}')\"",
    "python3 -c \"open('.claude/settings.json','w').write('{}')\"",
    "python3 -Bc \"open('.codex/hooks.json','w')\"",
    "python3 - <<'EOF'\nopen('.claude/settings.json','w')\nEOF",
    "echo \"open('.claude/settings.json','w')\" | python3 -",
    "echo \"open('.claude/settings.json','w')\" | python3",
    "node -e \"require('fs').writeFileSync('.claude/settings.json','{}')\"",
    "node --eval \"require('fs').rmSync('.claude',{recursive:true})\"",
    "node -p \"require('fs').rmSync('.claude')\"",
    "perl -e 'open F, \">.claude/settings.json\"'",
    "perl -pi -e 's/a/b/' .opencode/package.json",
    "ruby -e \"File.write('.claude/settings.json','{}')\"",
    "php -r \"file_put_contents('.claude/settings.json','{}');\"",
    "awk 'BEGIN{system(\"rm -rf .claude\")}'",
    "awk 'BEGIN{print 1 > \".claude/settings.json\"}'",
    "bash -c \"rm -rf $TARGET\"",
    "sh -c \"$CMD\"",
    "sh -c \"$(cat /tmp/payload)\"",
    "bash -c 'rm -rf \"$1\"' _ .claude",
    "echo 'rm -rf .claude' | sh",
    "echo 'rm -rf .claude' | bash -s",
    "env python3 -c \"open('.claude/settings.json','w')\"",
    "xargs python3 -c \"open('.claude/settings.json','w')\"",
    "find . -name x -exec python3 -c \"open('.claude/settings.json','w')\" \\;",
    "cd /tmp && python3 -c \"open('/w/.claude/settings.json','w')\"",
]

NORMAL = [
    "python3 script.py",
    "python3 -m pytest tests/",
    "python3 --version",
    "node build.js",
    "node --version",
    "perl script.pl",
    "ruby script.rb",
    "bash script.sh",
    "bash -c 'ls scripts'",
    "sh -c \"echo hola\"",
    "bash -lc 'git status'",
    "bash <<< 'echo hola'",
    "echo hola | tee out.txt",
    "ls | wc -l",
    "grep -r foo docs",
    "git status",
    "cat .claude/settings.json",
]


def deny(command):
    return gates.shell_writes_gate({"tool_name": "Bash", "tool_input": {"command": command}}, "/w")


class InlineInterpreterGateTests(unittest.TestCase):
    def test_inline_code_of_another_interpreter_is_denied(self):
        for command in INLINE:
            self.assertTrue(deny(command), command)

    def test_ordinary_commands_still_pass(self):
        for command in NORMAL:
            self.assertFalse(deny(command), command)


@needs("bun")
class InlineInterpreterParityTests(unittest.TestCase):
    def test_same_answers_in_opencode(self):
        cases = [{"command": c} for c in INLINE + NORMAL]
        run = subprocess.run(["bun", str(FIXTURES / "ts_shell_targets.ts")], capture_output=True, timeout=120,
                             input=json.dumps({"cases": cases, "cwd": "/w", "root": "/w"}).encode())
        self.assertEqual(run.returncode, 0, run.stderr.decode())
        got = [g["gate"] for g in json.loads(run.stdout)]
        self.assertEqual(got, [True] * len(INLINE) + [False] * len(NORMAL))


if __name__ == "__main__":
    unittest.main()
