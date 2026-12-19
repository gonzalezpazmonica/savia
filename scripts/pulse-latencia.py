#!/usr/bin/env python3
"""SE-559 S0 P1 — latencia de detección de Pulse, solo lectura.

Mide, en el ledger de Pulse (`eventos.jsonl`), el tiempo entre un `job_finished`
y el primer `aviso_respaldo` de su petición (primera acción de Pulse sobre ese fin).
Excluye los fines de clase `cuota` (espera por cuota, no es latencia de detección).
Solo imprime agregados: ni ids, ni rutas, ni textos. No escribe nada.

Uso: pulse-latencia.py [--data-dir DIR] [--log FICHERO] [--desde AAAA-MM-DD]
"""
import argparse
import json
import math
import os
import re
import sys
from datetime import datetime, timezone

MIN_N = 20     # por debajo: inconcluyente
MIN_N_P99 = 100  # por debajo: p99 no es fiable


def _ts(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()


def pct(sorted_vals, p):
    """Nearest-rank."""
    return sorted_vals[max(0, math.ceil(p / 100.0 * len(sorted_vals)) - 1)]


def default_dir():
    d = os.environ.get("PULSE_DATA_DIR")
    return d or os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "savia", "pulse")


def medir(path, desde=None):
    fin, avisos = {}, {}
    cuota = ilegibles = 0
    with open(path, encoding="utf-8", errors="replace") as f:
        for linea in f:
            try:
                e = json.loads(linea)
                at = _ts(e["at"])
            except (ValueError, KeyError, TypeError):
                ilegibles += 1
                continue
            if desde is not None and at < desde:
                continue
            if e.get("tipo") == "job_finished" and e.get("peticion_id"):
                fin.setdefault(e["peticion_id"], (at, e.get("clase")))
            elif e.get("tipo") == "aviso_respaldo" and e.get("ref"):
                avisos.setdefault(e["ref"], at)  # primer aviso
    lat, sin_aviso, negativos = [], 0, 0
    rango = []
    for pid, (t0, clase) in fin.items():
        if clase == "cuota":
            cuota += 1
            continue
        t1 = avisos.get(pid)
        if t1 is None:
            sin_aviso += 1
            continue
        if t1 < t0:
            negativos += 1
            continue
        lat.append(t1 - t0)
        rango += [t0, t1]
    return sorted(lat), cuota, sin_aviso, negativos, ilegibles, rango


def pasadas(log, desde=None):
    """(total, sin efecto) de las pasadas `deliver` del bucle, según su registro."""
    corte = datetime.fromtimestamp(desde, timezone.utc).strftime("%Y-%m-%d") if desde else ""
    total = vacias = 0
    dia = ""
    for linea in open(log, encoding="utf-8", errors="replace"):
        m = re.match(r"^(\d{4}-\d\d-\d\d)T.* pulse deliver$", linea)
        if m:
            dia = m.group(1)
            if dia >= corte:
                total += 1
            continue
        m = re.search(r"Avisos por respaldo: (\d+)\.", linea)
        if m and "Soul" in linea and dia >= corte and dia and int(m.group(1)) == 0:
            vacias += 1
    return total, vacias


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--data-dir", default=None)
    ap.add_argument("--log", default=None, help="registro del bucle de latido (opcional)")
    ap.add_argument("--desde", default=None, help="AAAA-MM-DD")
    a = ap.parse_args(argv)
    desde = datetime.strptime(a.desde, "%Y-%m-%d").replace(tzinfo=timezone.utc).timestamp() if a.desde else None
    path = os.path.join(a.data_dir or default_dir(), "eventos.jsonl")
    if not os.path.isfile(path) or os.path.getsize(path) == 0:
        print("latencia de detección: sin datos (ledger ausente o vacío)")
        return 0
    lat, cuota, sin_aviso, neg, ileg, rango = medir(path, desde)
    n = len(lat)
    if rango:
        f = lambda t: datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%d")
        print("rango: %s a %s (UTC)" % (f(min(rango)), f(max(rango))))
    print("fuente: ledger de Pulse; medida: job_finished -> primer aviso_respaldo")
    print("excluidos por cuota: %d; sin aviso aún: %d; incoherentes (aviso antes del fin): %d; líneas ilegibles: %d"
          % (cuota, sin_aviso, neg, ileg))
    if n == 0:
        print("latencia de detección: sin datos (ningún fin con aviso)")
    elif n < MIN_N:
        print("latencia de detección: inconcluyente (n=%d < %d)" % (n, MIN_N))
    else:
        print("n=%d" % n)
        print("p50: %d s" % pct(lat, 50))
        print("p95: %d s" % pct(lat, 95))
        print("p99: %d s%s" % (pct(lat, 99), "" if n >= MIN_N_P99 else " (n < %d: p99 poco fiable)" % MIN_N_P99))
    if a.log and os.path.isfile(a.log):
        total, vacias = pasadas(a.log, desde)
        print("pasadas de entrega: %d; sin efecto (0 avisos): %d" % (total, vacias))
    return 0


if __name__ == "__main__":
    sys.exit(main())
