"""Pruebas de seguridad cruzadas para los generadores de índices."""

from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path



REPO = Path(__file__).resolve().parents[1]


def run(command: list[str], *, cwd: Path, env: dict[str, str] | None = None,
        input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, cwd=cwd, env=env, input=input_text, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)


def proposal_index(tmp_path: Path, files: dict[str, str]) -> str:
    proposals = tmp_path / "propuestas"
    proposals.mkdir(parents=True)
    for name, body in files.items():
        (proposals / name).write_text(body, encoding="utf-8")
    target = tmp_path / "INDEX.md"
    env = os.environ | {"PROPUESTAS_DIR_OVERRIDE": str(proposals), "INDEX_FILE_OVERRIDE": str(target)}
    result = run(["bash", str(REPO / "scripts/propuestas-index-gen.sh")], cwd=tmp_path, env=env)
    assert result.returncode == 0, f"rc={result.returncode} stdout={result.stdout!r} stderr={result.stderr!r}"
    return target.read_text(encoding="utf-8")


def table_rows(markdown: str) -> list[str]:
    return [line for line in markdown.splitlines() if line.startswith("| ") and not line.startswith("|---")
            and "| ID |" not in line]


def markdown_cells(row: str) -> list[str]:
    return re.split(r"(?<!\\)\|", row)[1:-1]


def test_propuesta_name_and_header_each_produce_one_six_column_row(tmp_path: Path) -> None:
    output = proposal_index(tmp_path, {
        "ordinary.md": "---\nspec_id: SE-901\ntitle: Ordinary\nstatus: DRAFT\n---\n",
        "strange | <script>.md": "---\nspec_id: SE-902\ntitle: Other\nstatus: DRAFT\n---\n",
        "third.md": "---\nspec_id: SE-903\ntitle: A | B\nstatus: DRAFT\n---\n",
    })
    rows = table_rows(output)
    assert len(rows) == 3, output
    assert all(len(markdown_cells(row)) == 6 for row in rows), output


def test_propuesta_untrusted_name_or_header_cannot_add_html_columns_or_rows(tmp_path: Path) -> None:
    cases = [
        ("script-<script>alert(1).md", "safe"),
        ("safe.md", "<img src=x onerror=alert(1)>"),
        ("safe.md", "row\n| injected | x | x | x | x | x |"),
    ]
    for i, (filename, title) in enumerate(cases):
        output = proposal_index(tmp_path / str(i), {
            filename: f"---\nspec_id: SE-911\ntitle: {title}\nstatus: DRAFT\n---\n"
        })
        rows = table_rows(output)
        assert len(rows) == 1, output
        assert len(markdown_cells(rows[0])) == 6, output
        assert not re.search(r"<\s*(?:script|img)\b", output, re.I)


def test_proposal_generation_failure_keeps_published_index(tmp_path: Path) -> None:
    proposals = tmp_path / "propuestas"
    proposals.mkdir()
    (proposals / "one.md").write_text("---\nspec_id: SE-1\ntitle: ok\n---\n")
    target = tmp_path / "INDEX.md"
    target.write_text("previous published content\n")
    # Fail only the publication rename, after the complete replacement exists.
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    mv = bin_dir / "mv"
    mv.write_text("#!/bin/sh\nexit 73\n")
    mv.chmod(0o755)
    env = os.environ | {"PROPUESTAS_DIR_OVERRIDE": str(proposals), "INDEX_FILE_OVERRIDE": str(target),
                        "PATH": f"{bin_dir}:{os.environ['PATH']}"}
    result = run(["bash", str(REPO / "scripts/propuestas-index-gen.sh")], cwd=tmp_path, env=env)
    assert target.read_text() == "previous published content\n"


def test_agent_hook_logger_start_failure_preserves_agents_file(tmp_path: Path) -> None:
    """The hook must drain/handle logger failure without truncating AGENTS.md."""
    root = tmp_path / "repo"
    (root / ".opencode/agents").mkdir(parents=True)
    (root / ".claude/hooks").mkdir(parents=True)
    (root / ".claude/hooks/lib").mkdir()
    (root / "scripts").mkdir()
    shutil.copy(REPO / ".claude/hooks/agents-md-auto-regenerate.sh", root / ".claude/hooks/agents-md-auto-regenerate.sh")
    shutil.copy(REPO / "scripts/agents-md-generate.sh", root / "scripts/agents-md-generate.sh")
    shutil.copy(REPO / "scripts/agents-md-safe-log.py", root / "scripts/agents-md-safe-log.py")
    shutil.copy(REPO / "scripts/docs-identity-check.sh", root / "scripts/docs-identity-check.sh")
    shutil.copy(REPO / "scripts/savia-env.sh", root / "scripts/savia-env.sh")
    shutil.copytree(REPO / "scripts/dual-cli", root / "scripts/dual-cli")
    shutil.copytree(REPO / ".claude/hooks/lib", root / ".claude/hooks/lib", dirs_exist_ok=True)
    (root / ".claude/profiles").mkdir()
    shutil.copy(REPO / ".claude/profiles/savia.md", root / ".claude/profiles/savia.md")
    run(["git", "init", "-q"], cwd=root)
    (root / "AGENTS.md").write_text("previous published file\n")
    (root / ".opencode/agents/changed.md").write_text("---\nname: changed\ndescription: changed\n---\n")
    # Make the log path a directory: safe-log cannot open it as a regular file.
    log = root / "output/agent-runs/agents-md-regen.log"
    log.parent.mkdir(parents=True)
    log.mkdir()
    env = os.environ | {"CLAUDE_PROJECT_DIR": str(root), "PROJECT_ROOT": str(root), "SAVIA_SESSION_ACTIVE": "0"}
    for name in ("AGENTS_MD", "AGENTS_DIR"):
        env.pop(name, None)
    hook = ["bash", str(root / ".claude/hooks/agents-md-auto-regenerate.sh")]
    # Perfil standard: el hook de automatización no se ejecuta y no toca nada.
    result = run(hook, cwd=root, env=env | {"SAVIA_HOOK_PROFILE": "standard"}, input_text='{"stop":true}')
    assert result.returncode == 0
    assert (root / "AGENTS.md").read_text() == "previous published file\n"
    # Perfil strict: el hook regenera aunque el registrador falle, y el fichero queda entero.
    # El agente sin nombre hace que el generador escriba un aviso antes de llegar a `changed`.
    (root / ".opencode/agents/0-sin-nombre.md").write_text("---\ndescription: x\n---\n")
    result = run(hook, cwd=root, env=env | {"SAVIA_HOOK_PROFILE": "strict"}, input_text='{"stop":true}')
    assert result.returncode == 0
    assert "cannot write log" in result.stderr, result.stderr
    expected = run(["bash", str(root / "scripts/agents-md-generate.sh")], cwd=root, env=env)
    assert expected.returncode == 0, expected.stderr
    assert "| changed |" in expected.stdout
    assert (root / "AGENTS.md").read_text() == expected.stdout


def test_hook_registry_does_not_receive_control_sequences(tmp_path: Path) -> None:
    # Exercise safe-log directly, with control bytes supplied through stdin.
    root = tmp_path / "root"
    root.mkdir()
    log = root / "output/agent-runs/agents-md-regen.log"
    payload = "normal\x1b[31mred\x07\x1b]0;title\x07\n"
    result = run(["python3", str(REPO / "scripts/agents-md-safe-log.py"), str(root)],
                 cwd=tmp_path, input_text=payload)
    assert result.returncode == 0, result.stderr
    stored = log.read_text(encoding="utf-8")
    assert "\x1b" not in stored and "\x07" not in stored, repr(stored)


def test_generator_treats_shell_syntax_as_plain_input(tmp_path: Path) -> None:
    marker = tmp_path / "executed"
    payload = f"$(touch {marker})"
    output = proposal_index(tmp_path, {"literal.md": f"---\nspec_id: SE-999\ntitle: {payload}\n---\n"})
    assert not marker.exists()
    assert payload in output


if __name__ == "__main__":
    tests = [
        test_propuesta_name_and_header_each_produce_one_six_column_row,
        test_propuesta_untrusted_name_or_header_cannot_add_html_columns_or_rows,
        test_proposal_generation_failure_keeps_published_index,
        test_agent_hook_logger_start_failure_preserves_agents_file,
        test_hook_registry_does_not_receive_control_sequences,
        test_generator_treats_shell_syntax_as_plain_input,
    ]
    failures = 0
    for test in tests:
        with tempfile.TemporaryDirectory(prefix="savia-autoregeneradores-") as directory:
            try:
                test(Path(directory))
                print(f"PASS {test.__name__}")
            except Exception as error:
                failures += 1
                print(f"FAIL {test.__name__}: {error}")
    raise SystemExit(bool(failures))
