#!/usr/bin/env python3
"""SE-576 S2: los 10 casos inventados contra un Cortex real, en una carpeta temporal.

Uso: medir.py <ruta a savia-cortex/src/cli.ts> <ruta a node 22.16+>
"""
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

AQUI = Path(__file__).resolve().parent
ADAPTADOR = AQUI.parents[2] / "scripts" / "cortex-memory.py"
cli, node = sys.argv[1:3]
datos = json.loads((AQUI / "casos.json").read_text(encoding="utf-8"))

with tempfile.TemporaryDirectory() as casa:
    base = Path(casa) / ".savia" / "cortex-memory"
    base.mkdir(parents=True)
    (base / "config.json").write_text(json.dumps({"enabled": True, "cli": cli, "node": node}))
    ambito = base / "ambito.json"
    ambito.write_text(json.dumps({"principal": "savia", "namespace": "savia-memoria"}))
    entorno = {**os.environ, "HOME": casa, "XDG_STATE_HOME": str(Path(casa) / "estado"),
               "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_CODE_SESSION_ATTENDED": "1"}
    entorno.pop("CLAUDE_JOB_DIR", None)
    entorno.pop("CORTEX_STATE_DIR", None)

    for n, (clave, texto) in enumerate(datos["recuerdos"].items()):
        subprocess.run([node, "--disable-warning=ExperimentalWarning", "--experimental-strip-types", cli,
                        "observe", str(ambito), str(base / "cortex.sqlite")], env=entorno, check=True,
                       capture_output=True, text=True, input=json.dumps(
                           {"idempotency_key": f"caso-{clave}-0000", "source_ref": f"savia:{clave}",
                            "observed_at": f"2026-12-20T10:00:{n:02d}Z", "text": texto}))

    # La calidad se mide con plazo holgado, para no confundirla con la carga de la máquina.
    holgado = ("import runpy,sys;g=runpy.run_path(sys.argv[1]);f=g['corre_sola'];"
               "f.__globals__['PLAZO_SOLA_S']=30;f('recall')")
    aciertos = colados = perdidos = a_tiempo = 0
    tiempos = []
    for i, caso in enumerate(datos["casos"], 1):
        def pide(orden, sesion):
            return subprocess.run(orden, env=entorno, check=True, capture_output=True, text=True,
                                  input=json.dumps({"session_id": sesion, "prompt": caso["mensaje"]})).stdout

        antes = time.monotonic()
        real = pide([sys.executable, str(ADAPTADOR), "hook", "recall"], f"real-{i}")
        tiempos.append(time.monotonic() - antes)
        a_tiempo += "sigo sin tus recuerdos" not in real
        r = pide([sys.executable, "-c", holgado, str(ADAPTADOR)], f"caso-{i}")
        salida = json.loads(r)["hookSpecificOutput"]["additionalContext"] if r else ""
        if "sigo sin tus recuerdos" in salida:
            sys.exit(f"caso {i}: {salida}")
        dados = [k for k, t in datos["recuerdos"].items() if json.dumps(t, ensure_ascii=False) in salida]
        de_mas = [k for k in dados if k not in caso["esperados"]]
        faltan = [k for k in caso["esperados"] if k not in dados]
        aciertos += not faltan and (bool(caso["esperados"]) or not dados)
        colados += len(de_mas)
        perdidos += len(faltan)
        print(f"caso {i:2}: esperados {caso['esperados']} entregados {dados}")

print(f"aciertos {aciertos}/{len(datos['casos'])} · colados {colados} · esperados sin entregar {perdidos}")
print(f"con el plazo real de 1 s: {a_tiempo}/{len(tiempos)} contestan; máximo {max(tiempos):.2f} s")
