"""Auditoría 7 (llm-training): tracker sin texto, rutas acotadas, dataset sin prompt/respuesta."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TRACK_DIR = ROOT / "scripts" / "cross-turn-correlation"
PREPARE = ROOT / "scripts" / "llm-training" / "prepare-training-data.sh"
SECRET = "dni 12345678Z de Fulanita Perez"


def _ws(tmp_path: Path) -> Path:
    """Workspace falso: copia de track.py en scripts/cross-turn-correlation/."""
    d = tmp_path / "ws" / "scripts" / "cross-turn-correlation"
    d.mkdir(parents=True)
    for f in TRACK_DIR.iterdir():
        if f.is_file():
            shutil.copy(f, d / f.name)
    return tmp_path / "ws"


def _run_track(ws: Path, env_extra: dict, *args: str):
    env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_PROJECT_DIR", "SAVIA_HARDENING_LOG")}
    env.update(env_extra)
    return subprocess.run(
        ["python3", str(ws / "scripts/cross-turn-correlation/track.py"), *args],
        capture_output=True, text=True, env=env,
    )


def test_jsonl_has_no_input_text(tmp_path):
    ws = _ws(tmp_path)
    r = _run_track(ws, {}, "--session", "s1", "--turn", "t1", "--text", SECRET)
    assert r.returncode == 0, r.stderr
    raw = (ws / "output/cross-turn/s1.jsonl").read_text()
    assert "12345678Z" not in raw and "Fulanita" not in raw and "dni" not in raw
    entry = json.loads(raw.splitlines()[0])
    assert "snippet" not in entry
    assert entry["domain"] == "benign"


def test_telemetry_path_outside_output_rejected(tmp_path):
    ws = _ws(tmp_path)
    out = tmp_path / "fuera" / "t.jsonl"
    r = _run_track(ws, {"SAVIA_HARDENING_LOG": str(out)}, "--session", "s1", "--turn", "t1", "--text", "hola")
    assert r.returncode != 0
    assert not out.parent.exists()
    assert not (ws / "output/cross-turn/s1.jsonl").exists()


def test_telemetry_symlink_escape_rejected(tmp_path):
    ws = _ws(tmp_path)
    (ws / "output").mkdir()
    fuera = tmp_path / "fuera"
    fuera.mkdir()
    (ws / "output" / "lnk").symlink_to(fuera)
    r = _run_track(ws, {"SAVIA_HARDENING_LOG": str(ws / "output/lnk/t.jsonl")},
                   "--session", "s1", "--turn", "t1", "--text", "hola")
    assert r.returncode != 0
    assert not (fuera / "t.jsonl").exists()


def test_project_dir_outside_workspace_rejected(tmp_path):
    ws = _ws(tmp_path)
    other = tmp_path / "otro"
    other.mkdir()
    r = _run_track(ws, {"CLAUDE_PROJECT_DIR": str(other)}, "--session", "s1", "--turn", "t1", "--text", "hola")
    assert r.returncode != 0
    assert not (other / "output").exists()


def test_telemetry_under_output_accepted(tmp_path):
    ws = _ws(tmp_path)
    log = ws / "output" / "sub" / "t.jsonl"
    r = _run_track(ws, {"SAVIA_HARDENING_LOG": str(log)}, "--session", "s1", "--turn", "t1", "--text", "hola")
    assert r.returncode == 0, r.stderr
    assert log.exists()


def _prepare(tmp_path: Path, lines: list[str], extra=()):
    base = tmp_path / "base"
    (base / "scripts/llm-training").mkdir(parents=True)
    shutil.copy(PREPARE, base / "scripts/llm-training/prepare-training-data.sh")
    traces = base / "output/agent-traces"
    traces.mkdir(parents=True)
    (traces / "a.jsonl").write_text("\n".join(lines) + "\n")
    r = subprocess.run(["bash", str(base / "scripts/llm-training/prepare-training-data.sh"),
                        "--agent", "dev", *extra], capture_output=True, text=True)
    out = base / "output/training-data/dev-alpaca.jsonl"
    return r, out


def test_prepare_never_copies_prompt_or_response(tmp_path):
    rec = {"agent": "dev", "success": True, "prompt": SECRET, "response": "token sk-abc123 " + SECRET}
    r, out = _prepare(tmp_path, [json.dumps(rec)])
    data = out.read_text() if out.exists() else ""
    assert "12345678Z" not in data and "sk-abc123" not in data
    assert "excluid" in (r.stdout + r.stderr).lower()


def test_prepare_non_json_line_warned_not_crash(tmp_path):
    good = {"agent": "dev", "success": True, "prompt": "p", "response": "r"}
    r, out = _prepare(tmp_path, ['{"agent":"dev" roto', json.dumps(good)])
    assert "unbound variable" not in r.stderr
    assert "no es JSON" in (r.stdout + r.stderr)
    assert r.returncode == 0


def test_prepare_success_from_record_itself(tmp_path):
    fail = {"agent": "dev", "success": False, "prompt": "p", "response": "r"}
    ok = {"agent": "dev", "success": True, "prompt": "p2", "response": "r2"}
    r, out = _prepare(tmp_path, [json.dumps(fail), json.dumps(ok)])
    txt = r.stdout
    assert "success=false" in txt.lower() or "descartad" in txt.lower() or "excluid" in txt.lower()
    assert "unbound variable" not in r.stderr


def _prepare_out(tmp_path: Path, output: str, agent="dev"):
    base = tmp_path / "base"
    (base / "scripts/llm-training").mkdir(parents=True)
    shutil.copy(PREPARE, base / "scripts/llm-training/prepare-training-data.sh")
    (base / "output/agent-traces").mkdir(parents=True)
    return base, subprocess.run(
        ["bash", str(base / "scripts/llm-training/prepare-training-data.sh"),
         "--agent", agent, "--output", output], capture_output=True, text=True)


def test_prepare_output_outside_output_dir_rejected_no_truncate(tmp_path):
    victim = tmp_path / "fuera.txt"
    victim.write_text("contenido previo")
    _, r = _prepare_out(tmp_path, str(victim))
    assert r.returncode != 0
    assert victim.read_text() == "contenido previo"


def test_prepare_output_new_external_not_created(tmp_path):
    target = tmp_path / "nuevo" / "x.jsonl"
    _, r = _prepare_out(tmp_path, str(target))
    assert r.returncode != 0
    assert not target.exists()


def test_prepare_output_dotdot_escape_rejected(tmp_path):
    victim = tmp_path / "base" / "victima.txt"
    victim.parent.mkdir(parents=True)
    victim.write_text("previo")
    _, r = _prepare_out(tmp_path, str(tmp_path / "base/output/../victima.txt"))
    assert r.returncode != 0
    assert victim.read_text() == "previo"


def test_prepare_output_symlink_escape_rejected(tmp_path):
    base = tmp_path / "base"
    (base / "output").mkdir(parents=True)
    fuera = tmp_path / "fuera"
    fuera.mkdir()
    (fuera / "t.jsonl").write_text("previo")
    (base / "output" / "lnk").symlink_to(fuera)
    _, r = _prepare_out(tmp_path, str(base / "output/lnk/t.jsonl"))
    assert r.returncode != 0
    assert (fuera / "t.jsonl").read_text() == "previo"


def test_prepare_agent_name_traversal_rejected(tmp_path):
    _, r = _prepare_out_default(tmp_path, "../../evil")
    assert r.returncode != 0
    assert not (tmp_path / "evil-alpaca.jsonl").exists()
    assert not (tmp_path / "base" / "evil-alpaca.jsonl").exists()


def _prepare_out_default(tmp_path: Path, agent: str):
    base = tmp_path / "base"
    (base / "scripts/llm-training").mkdir(parents=True)
    shutil.copy(PREPARE, base / "scripts/llm-training/prepare-training-data.sh")
    (base / "output/agent-traces").mkdir(parents=True)
    return base, subprocess.run(
        ["bash", str(base / "scripts/llm-training/prepare-training-data.sh"), "--agent", agent],
        capture_output=True, text=True)


def test_prepare_output_under_output_accepted(tmp_path):
    base, r = _prepare_out(tmp_path, str(tmp_path / "base/output/training-data/ok.jsonl"))
    assert r.returncode == 0, r.stderr
    assert (base / "output/training-data/ok.jsonl").exists()
