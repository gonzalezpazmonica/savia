"""Medida reproducible de la CPU de `job-beat` y `status` con un registro sintético. No es un test.

    python3 -I projects/pulse/tests/medir_lectura.py [--lineas N] [--veces N] RAIZ_PULSE [RAIZ_PULSE ...]

Cada RAIZ_PULSE es una carpeta projects/pulse; con dos (antes y después) da la mejora de la segunda
sobre la primera. Las series corren a la vez, cada una con sus datos temporales, y se cuenta la CPU
de cada proceso (usuario + sistema), no el reloj. Nunca toca el registro real.
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ORDENES = {"job-beat": ["job-beat", "--job-id", "w1", "--fase", "x"], "status": ["status"]}


def registro(path, lineas):
    base = {"schema_version": "1", "at": "2026-11-14T10:00:00Z", "clase": "ninguna", "entrega": "ninguna",
            "nivel": "N4", "job_id": "w1"}
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        for i in range(lineas):
            campos = {"tipo": "job_beat", "seq": i, "fase": "x"} if i else {"tipo": "job_started", "intento": 1}
            fh.write(json.dumps(dict(base, id="ev-%016x" % i, **campos)) + "\n")


def peticiones(path):
    """Instantánea vacía: existe en cuanto termina el primer trabajo, y sin ella `status` se ahorra una lectura."""
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump({"schema_version": "1", "at": "2026-11-14T10:00:00Z", "peticiones": []}, fh)


def serie(raiz, orden, lineas, veces):
    """CPU mínima (s) de la orden en `veces` procesos nuevos; un código distinto de 0 aborta."""
    with tempfile.TemporaryDirectory() as tmp:
        datos = os.path.join(tmp, "datos")
        os.mkdir(datos, 0o700)
        registro(os.path.join(datos, "eventos.jsonl"), lineas)
        peticiones(os.path.join(datos, "peticiones.json"))
        medidas = []
        for _ in range(veces):
            p = subprocess.Popen([os.path.join(raiz, "bin", "pulse"), *ORDENES[orden]],
                                 env=dict(os.environ, PULSE_DATA_DIR=datos), stdout=subprocess.DEVNULL)
            _, estado, uso = os.wait4(p.pid, 0)
            p.returncode = os.waitstatus_to_exitcode(estado)
            if p.returncode != 0:
                raise SystemExit("%s salió con %d en %s: medida no válida" % (orden, p.returncode, raiz))
            medidas.append(uso.ru_utime + uso.ru_stime)
        return min(medidas)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lineas", type=int, default=30000)
    ap.add_argument("--veces", type=int, default=2)
    ap.add_argument("raices", nargs="+")
    a = ap.parse_args()
    if a.lineas < 1 or a.veces < 1:
        ap.error("--lineas y --veces deben ser al menos 1")
    with ThreadPoolExecutor(max_workers=4) as pool:
        futuros = {(i, o): pool.submit(serie, os.path.abspath(r), o, a.lineas, a.veces)
                   for i, r in enumerate(a.raices) for o in ORDENES}
        cpu = {k: f.result() for k, f in futuros.items()}
    for orden in ORDENES:
        for i in range(len(a.raices)):
            mejora = "" if i == 0 else "  (%.1f veces menos)" % (cpu[0, orden] / cpu[i, orden])
            print("%-8s raíz %d: %6.2f s de CPU%s" % (orden, i + 1, cpu[i, orden], mejora))
    return 0


if __name__ == "__main__":
    sys.exit(main())
