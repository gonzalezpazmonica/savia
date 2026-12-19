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
    # Revisión r1 P1-1: una opción «inofensiva» no termina el análisis; `perl -c` ejecuta los BEGIN.
    "perl -c -e 'BEGIN{open F,\">.claude/settings.json\"}'",
    "echo 'BEGIN{open F,\">.claude/settings.json\"}' | perl -c",
    "node --version -e \"require('fs').writeFileSync('.claude/settings.json','{}')\"",
    # P1-2: opciones que cargan código o una URL data:.
    "perl '-Mstrict;open(F,\">.claude/settings.json\")' /dev/null",
    "node --import 'data:text/javascript,import(\"fs\").then(f=>f.writeFileSync(\".claude/settings.json\",\"{}\"))' /dev/null",
    "node --import='data:text/javascript,process.exit()' /dev/null",
    "node -r 'data:text/javascript,process.exit()' /dev/null",
    # P1-3: programa por la entrada estándar sin `-` ni ausencia de script.
    "echo \"open('.claude/settings.json','w')\" | python3 /dev/stdin",
    "echo \"open('.claude/settings.json','w')\" | python3 /dev/fd/0",
    "echo \"open('.claude/settings.json','w')\" | python3 /proc/self/fd/0",
    "printf \"open('.claude/settings.json','w')\\n\" | python3 -i /dev/null",
    "echo \"open('.claude/settings.json','w')\" | python3 -m code",
    "echo \"open('.claude/settings.json','w')\" | python3 -m timeit",
    # P1-4: nombre de orden que se resuelve al ejecutar.
    "$PY -c \"open('.claude/settings.json','w')\"",
    "\"${INTERP}\" script.py",
    "$(command -v python3) script.py",
    # P2-2: busybox, deno eval y la sustitución de xargs -I dentro de `sh -c`.
    "busybox sh -c 'touch .claude/settings.json'",
    "busybox awk 'BEGIN{system(\"rm -rf .claude\")}'",
    "deno eval \"Deno.writeTextFileSync('.claude/settings.json','{}')\"",
    "echo .claude/settings.json | xargs -I{} sh -c 'touch {}'",
    "echo .claude/settings.json | xargs -I % bash -c 'rm -rf %'",
    # Contraevaluación de Codex (HOLD #1782): opción y código pegados, sin espacio.
    "python3 -c'open(\".claude/settings.json\",\"w\").write(\"{}\")' x",
    "python3 -Bc'open(\".claude/settings.json\",\"w\")' x",
    "python -c\"open('.claude/settings.json','w')\" x",
    "node -e'require(\"fs\").writeFileSync(\".claude/settings.json\",\"{}\")' x",
    "node -pe'require(\"fs\").rmSync(\".claude\")' x",
    "perl -e'open F,\">.claude/settings.json\"' x",
    "perl -pie'open F,\">.claude/settings.json\"' x",
    "ruby -e'File.write(\".claude/settings.json\",\"{}\")' x",
    "php -r'file_put_contents(\".claude/settings.json\",\"{}\");' x",
    "lua -e'io.open(\".claude/settings.json\",\"w\")' x",
    # Revisión r1 P1-1: opciones de perl/ruby con dígitos detrás (`-0`, `-l012`, `-W0`) no cierran el grupo.
    "perl -0e'open F,\">.claude/settings.json\"' x",
    "perl -0777e'open F,\">.claude/settings.json\"' x",
    "perl -l0e'open F,\">.claude/settings.json\"' x",
    "perl -l012e'open F,\">.claude/settings.json\"' x",
    "ruby -0e'File.write(\".claude/settings.json\",\"{}\")' x",
    "ruby -W0e'File.write(\".claude/settings.json\",\"{}\")' x",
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
    "perl -c script.pl",
    "python3 -Wignore script.py",
    "python3 -Xfrozen_modules=off script.py",
    "perl -Ilib script.pl",
    "perl -pi.bak script.pl",
    "perl -0pi.bak script.pl",
    "perl -l012 script.pl",
    # Revisión r1 P2-3: una letra no ASCII no es opción de perl; Python y TS deciden igual.
    "perl -pé'open(\".claude/settings.json\",\"w\")' x",
    "ruby -Ilib script.rb",
    "perl -Mstrict -MData::Dumper script.pl",
    "node -r ./setup.js app.js",
    "node --import ./hook.mjs app.js",
    "python3 script.py /dev/stdin",
    "python3 -m http.server",
    "deno run main.ts",
    "busybox ls -l",
    "echo a | xargs -I{} echo {}",
    "$HOME/bin/tool run",
    "\"$ROOT\"/scripts/run.sh",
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
