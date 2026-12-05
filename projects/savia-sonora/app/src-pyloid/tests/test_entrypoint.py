"""SE-537 S2: el punto de entrada sobrevive al `spawn` del worker de voz.

`tts_worker.py` arranca su hijo con `mp.get_context("spawn")`. Con spawn el
hijo ejecuta el `main.py` del padre como `__mp_main__` antes de llegar a su
función. Si `main.py` crea la app en el nivel superior, el hijo levanta otra
Pyloid con su oyente de teclado y nunca llega a `_child_main`: la voz no
arranca. `main.py` tiene que ser un lanzador sin efectos laterales, con el
arranque bajo `if __name__ == "__main__":` y `freeze_support()` primero
(bundle congelado).
"""
import ast
import os
import subprocess
import sys
import textwrap
from pathlib import Path

SRC = Path(__file__).resolve().parents[1]
MAIN = SRC / "main.py"

_ALLOWED_IMPORTS = {"sys", "os", "multiprocessing"}


def _is_main_guard(node) -> bool:
    if not isinstance(node, ast.If):
        return False
    t = node.test
    return (
        isinstance(t, ast.Compare)
        and isinstance(t.left, ast.Name) and t.left.id == "__name__"
        and len(t.ops) == 1 and isinstance(t.ops[0], ast.Eq)
        and isinstance(t.comparators[0], ast.Constant)
        and t.comparators[0].value == "__main__"
    )


def _top_level_problems(tree) -> list[str]:
    problems = []
    guards = 0
    for node in tree.body:
        if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant):
            continue  # docstring
        if isinstance(node, ast.Import):
            bad = [a.name for a in node.names if a.name not in _ALLOWED_IMPORTS]
            if bad:
                problems.append(f"línea {node.lineno}: import {bad} en el nivel superior")
            continue
        if _is_main_guard(node):
            guards += 1
            continue
        problems.append(f"línea {node.lineno}: {type(node).__name__} en el nivel superior")
    if guards != 1:
        problems.append(f"{guards} guardas __main__ (se espera 1)")
    return problems


def _guard(tree):
    return next(n for n in tree.body if _is_main_guard(n))


def test_main_has_no_top_level_side_effects():
    tree = ast.parse(MAIN.read_text(encoding="utf-8"))
    problems = _top_level_problems(tree)
    assert not problems, problems


def test_freeze_support_runs_first_under_the_guard():
    tree = ast.parse(MAIN.read_text(encoding="utf-8"))
    assert not _top_level_problems(tree)
    first = _guard(tree).body[0]
    assert isinstance(first, ast.Expr) and isinstance(first.value, ast.Call)
    func = first.value.func
    assert isinstance(func, ast.Attribute) and func.attr == "freeze_support"
    assert isinstance(func.value, ast.Name) and func.value.id == "multiprocessing"


def _run(code: str, cwd: Path, timeout: int = 60) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env["PYTHONPATH"] = str(cwd)
    return subprocess.run(
        [sys.executable, "-c", code], cwd=str(cwd), env=env,
        capture_output=True, text=True, timeout=timeout,
    )


def _stub_app(tmp_path: Path, body: str = "") -> Path:
    """`app_main` falso: cada ejecución deja una línea en `log`.

    Se ejecuta una copia de `main.py` junto al falso para que `import
    app_main` nunca encuentre el de verdad (sys.path[0] es el dir del guion).
    """
    (tmp_path / "main.py").write_text(MAIN.read_text(encoding="utf-8"), encoding="utf-8")
    log = tmp_path / "log"
    (tmp_path / "app_main.py").write_text(textwrap.dedent(f"""
        with open({str(log)!r}, "a") as fh:
            fh.write("app\\n")
    """) + textwrap.dedent(body), encoding="utf-8")
    return log


def test_spawn_child_does_not_rerun_the_app(tmp_path):
    """Como el hijo de spawn: `main.py` ejecutado como `__mp_main__`."""
    assert not _top_level_problems(ast.parse(MAIN.read_text(encoding="utf-8")))
    log = _stub_app(tmp_path)
    r = _run(f"import runpy; runpy.run_path({str(tmp_path / 'main.py')!r}, run_name='__mp_main__')", tmp_path)
    assert r.returncode == 0, r.stderr
    assert not log.exists(), log.read_text()


def test_launcher_runs_the_app_as_main(tmp_path):
    assert not _top_level_problems(ast.parse(MAIN.read_text(encoding="utf-8")))
    log = _stub_app(tmp_path)
    r = _run(f"import runpy; runpy.run_path({str(tmp_path / 'main.py')!r}, run_name='__main__')", tmp_path)
    assert r.returncode == 0, r.stderr
    assert log.read_text() == "app\n"


def test_real_spawn_from_main_runs_the_app_once(tmp_path):
    """Spawn real desde `main.py`: el hijo hace su trabajo y la app no se repite."""
    assert not _top_level_problems(ast.parse(MAIN.read_text(encoding="utf-8")))
    child_log = tmp_path / "child"
    (tmp_path / "spawn_helper.py").write_text(textwrap.dedent(f"""
        def child():
            with open({str(child_log)!r}, "a") as fh:
                fh.write("child\\n")
    """), encoding="utf-8")
    log = _stub_app(tmp_path, """
        import multiprocessing as mp
        import spawn_helper
        p = mp.get_context("spawn").Process(target=spawn_helper.child)
        p.start()
        p.join(30)
        assert p.exitcode == 0, p.exitcode
    """)
    env = dict(os.environ)
    env["PYTHONPATH"] = str(tmp_path)
    r = subprocess.run([sys.executable, str(tmp_path / "main.py")], cwd=str(tmp_path), env=env,
                       capture_output=True, text=True, timeout=90)
    assert r.returncode == 0, r.stderr
    assert child_log.read_text() == "child\n"
    assert log.read_text() == "app\n"
