"""Regresiones de la auditoría externa de digestores (bc04e00).

1. digest-extract.sh: la contención de rutas comparaba por prefijo de texto,
   así que `<root>-escape/doc` pasaba para `<root>`.
2. meetings_auto_digest.py: terminaba con rc=0 aunque `failed` > 0.
"""
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

DIGEST_EXTRACT = ROOT / "scripts" / "digest-extract.sh"


def _run_extract(workspace: Path, *args: str):
    # markitdown falso: la contención de la salida se comprueba tras extraer.
    stub = workspace.parent / "stub"
    stub.mkdir(exist_ok=True)
    (stub / "markitdown.py").write_text(
        "__version__ = 'stub'\n"
        "class _R:\n    text_content = 'texto extraido'\n"
        "class MarkItDown:\n    def convert_local(self, p):\n        return _R()\n",
        encoding="utf-8",
    )
    env = {
        "PATH": "/usr/bin:/bin:/usr/local/bin",
        "WORKSPACE_ROOT": str(workspace),
        "PYTHONPATH": str(stub),
    }
    return subprocess.run(
        ["bash", str(DIGEST_EXTRACT), *args],
        capture_output=True, text=True, env=env, timeout=60,
    )


def test_input_en_directorio_hermano_con_mismo_prefijo_se_rechaza(tmp_path):
    ws = tmp_path / "workspace"
    ws.mkdir()
    escape = tmp_path / "workspace-escape"
    escape.mkdir()
    doc = escape / "doc.txt"
    doc.write_text("secreto ajeno al workspace\n", encoding="utf-8")
    r = _run_extract(ws, str(doc))
    assert r.returncode == 1
    assert "outside WORKSPACE_ROOT" in r.stderr


def test_output_en_directorio_hermano_con_mismo_prefijo_se_rechaza(tmp_path):
    ws = tmp_path / "workspace"
    ws.mkdir()
    escape = tmp_path / "workspace-escape"
    escape.mkdir()
    doc = ws / "doc.txt"
    doc.write_text("contenido dentro del workspace que es largo\n", encoding="utf-8")
    out = escape / "out.md"
    r = _run_extract(ws, str(doc), "--output", str(out))
    assert not out.exists()
    assert r.returncode == 1
    assert "Output path outside WORKSPACE_ROOT" in r.stderr


def test_input_dentro_del_workspace_no_se_rechaza_por_contencion(tmp_path):
    ws = tmp_path / "workspace"
    ws.mkdir()
    doc = ws / "doc.txt"
    doc.write_text("contenido dentro\n", encoding="utf-8")
    r = _run_extract(ws, str(doc))
    assert "outside WORKSPACE_ROOT" not in r.stderr


def test_sin_realpath_la_contencion_falla_cerrado(tmp_path):
    ws = tmp_path / "workspace"
    ws.mkdir()
    escape = tmp_path / "workspace-escape"
    escape.mkdir()
    (escape / "doc.txt").write_text("secreto ajeno al workspace\n", encoding="utf-8")
    fake = tmp_path / "fakebin"
    fake.mkdir()
    rp = fake / "realpath"
    rp.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
    rp.chmod(0o755)
    stub = tmp_path / "stub"
    stub.mkdir()
    (stub / "markitdown.py").write_text(
        "__version__ = 'stub'\n"
        "class _R:\n    text_content = 'texto extraido'\n"
        "class MarkItDown:\n    def convert_local(self, p):\n        return _R()\n",
        encoding="utf-8",
    )
    env = {
        "PATH": f"{fake}:/usr/bin:/bin:/usr/local/bin",
        "WORKSPACE_ROOT": str(ws),
        "PYTHONPATH": str(stub),
    }
    r = subprocess.run(
        ["bash", str(DIGEST_EXTRACT), f"{ws}/../workspace-escape/doc.txt"],
        capture_output=True, text=True, env=env, timeout=60,
    )
    assert r.returncode != 0
    assert "realpath" in r.stderr
    assert "texto extraido" not in r.stdout


def _run_extract_realpath_falla_para_salida(tmp_path, out_rel):
    """realpath falso: resuelve todo salvo rutas que contienen `/enlace`."""
    ws = tmp_path / "workspace"
    ws.mkdir()
    fuera = tmp_path / "fuera"
    fuera.mkdir()
    (ws / "enlace").symlink_to(fuera)
    (ws / "doc.txt").write_text("contenido dentro del workspace\n", encoding="utf-8")
    fake = tmp_path / "fakebin"
    fake.mkdir()
    rp = fake / "realpath"
    rp.write_text(
        '#!/bin/sh\nfor a in "$@"; do case "$a" in */enlace/*|*/enlace) exit 1;; esac; done\n'
        'exec /usr/bin/realpath "$@"\n',
        encoding="utf-8",
    )
    rp.chmod(0o755)
    stub = tmp_path / "stub"
    stub.mkdir()
    (stub / "markitdown.py").write_text(
        "__version__ = 'stub'\n"
        "class _R:\n    text_content = 'texto extraido'\n"
        "class MarkItDown:\n    def convert_local(self, p):\n        return _R()\n",
        encoding="utf-8",
    )
    env = {
        "PATH": f"{fake}:/usr/bin:/bin:/usr/local/bin",
        "WORKSPACE_ROOT": str(ws),
        "PYTHONPATH": str(stub),
    }
    r = subprocess.run(
        ["bash", str(DIGEST_EXTRACT), str(ws / "doc.txt"), "--output", str(ws / out_rel)],
        capture_output=True, text=True, env=env, timeout=60,
    )
    return ws, fuera, r


def test_output_bajo_symlink_con_realpath_roto_falla_cerrado(tmp_path):
    ws, fuera, r = _run_extract_realpath_falla_para_salida(tmp_path, "enlace/out.md")
    assert r.returncode != 0
    assert "realpath" in r.stderr
    assert not (fuera / "out.md").exists()


def test_output_legitimo_dentro_del_workspace_con_realpath_sano(tmp_path):
    ws, fuera, r = _run_extract_realpath_falla_para_salida(tmp_path, "salida.md")
    assert r.returncode == 0, r.stderr
    assert (ws / "salida.md").exists()
    assert not (fuera / "salida.md").exists()


def test_main_devuelve_rc_distinto_de_cero_si_hay_fallos(tmp_path):
    vtt_dir = tmp_path / "vtt"
    vtt_dir.mkdir()
    (vtt_dir / "20260430-demo.vtt").write_text("WEBVTT\n", encoding="utf-8")
    target = tmp_path / "out"
    target.mkdir()
    r = subprocess.run(
        [sys.executable, "-c",
         "import sys; sys.path.insert(0, %r); import meetings_auto_digest as m;"
         "m.extract_text = lambda p: ''; sys.exit(m.main())" % str(ROOT / "scripts"),
         "--vtt-dir", str(vtt_dir), "--target-dir", str(target)],
        capture_output=True, text=True, timeout=60,
    )
    assert "failed: 1" in r.stderr
    assert r.returncode != 0
