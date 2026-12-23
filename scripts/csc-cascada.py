#!/usr/bin/env python3
"""csc-cascada.py — SE-557 P2: experimento prerregistrado de cascada de modelos.

Por tipo de tarea y modelo autor, sobre las mismas trazas y libros que csc-cadenas.py:
  a = coste de la ruta barata (todo hasta el primer veredicto)
  b = coste extra de escalar (todo lo posterior a un primer HOLD, media de las cadenas con
      trabajo posterior; sin ese trabajo b es desconocido, nunca 0)
  p = probabilidad de APPROVE en el primer veredicto
  coste de la cascada = a + (1 - p)·b; ahorra solo si p > a/b.
El trabajo posterior a un APPROVE inicial no entra en a ni en b: se cuenta aparte.
Intervalos por remuestreo de cadenas. Sin prerregistro fechado no calcula nada.
Solo lectura: no escribe ficheros, no cambia enrutado ni gates. Python estándar.

Uso:
  csc-cascada.py --trazas DIR --cadenas DIR --prerregistro F.json [--hasta FECHA]
                 [--formato texto|json]

Salida: 0 con informe (también si todo es inconcluyente); 2 si falta un directorio o el
prerregistro no es válido.
"""
import argparse
import hashlib
import importlib.util
import json
import random
import re
import sys
from datetime import datetime
from pathlib import Path

_spec = importlib.util.spec_from_file_location("csc_cadenas", Path(__file__).with_name("csc-cadenas.py"))
csc = importlib.util.module_from_spec(_spec)
sys.dont_write_bytecode = True
_spec.loader.exec_module(csc)

CABECERA = ["coste teórico del cliente, no facturado", "satisfacción = APPROVE de la revisora",
            "solo lectura: no cambia enrutado ni gates"]
CLAVES = ("fecha", "n_min", "remuestreos", "semilla", "margen_no_inferioridad", "tipos")


def leer_prerregistro(ruta):
    """Devuelve el prerregistro validado con su huella. ValueError si no sirve."""
    try:
        crudo = Path(ruta).read_bytes()
        p = json.loads(crudo)
        faltan = [k for k in CLAVES if k not in p]
        if faltan:
            raise ValueError("faltan " + ", ".join(faltan))
        fecha = csc.con_zona(datetime.fromisoformat(p["fecha"]))
        p["tipos"] = [(nombre, re.compile(patron)) for nombre, patron in p["tipos"]]
        for k in ("n_min", "remuestreos"):
            if not isinstance(p[k], int) or p[k] < 1:
                raise ValueError(f"{k} debe ser un entero >= 1")
    except (OSError, ValueError, TypeError, re.error) as e:
        raise ValueError(str(e))
    if fecha > datetime.now().astimezone():
        raise ValueError("fechado en el futuro: el prerregistro va antes del resultado")
    p["sha256"] = hashlib.sha256(crudo).hexdigest()
    p["_fecha"] = fecha
    return p


def dominante(e):
    """Modelo que más costó en un elemento (los auxiliares no cuentan)."""
    return max(sorted(e["_modelos"]), key=e["_modelos"].get) if e["_modelos"] else None


def leer_trazas(trazas_dir, cadenas):
    """Elementos de cada cadena con su fase e instante, más huérfanas y líneas malformadas."""
    acum, huerfanas, malformadas, marcas = {}, 0, 0, []
    for p in sorted(trazas_dir.glob("*.jsonl")):
        t = csc.leer_traza(p)
        malformadas += t["malformadas"]
        m = csc.NOMBRE_TRAZA.match(p.name)
        try:
            marca = csc.con_zona(datetime.strptime(m["marca"], "%Y%m%dT%H%M%S")) if m else None
        except ValueError:
            marca = None
        if marca:
            marcas.append(marca)
        if not marca or m["cadena"] not in cadenas:
            huerfanas += 1
            continue
        for e in t["elementos"]:
            e["_fase"], e["_marca"] = csc.grupo_fase(m["fase"]), marca
            acum.setdefault(m["cadena"], []).append(e)
    return acum, huerfanas, malformadas, (min(marcas) if marcas else None)


def observar(cadena, elementos):
    """Parte una cadena cerrada en ruta barata (a) y escalado (b) por su primer veredicto."""
    instante, veredicto = cadena["veredictos"][0]
    _, efectivos = csc.resumir(elementos)
    if not efectivos or any(e["coste_usd"] is None for e in efectivos):
        return None
    antes = [e for e in efectivos if e["_marca"] < instante]
    despues = [e for e in efectivos if e["_marca"] >= instante]
    autoras = sorted((e for e in antes if e["_fase"] == "maker"), key=lambda e: e["coste_usd"])
    autor = dominante(autoras[-1]) if autoras else None
    if autor is None:
        return None
    primera = veredicto == "APPROVE"
    coste_despues = sum(e["coste_usd"] for e in despues) if despues else None
    return {
        "modelo": autor,
        "primera": primera,
        "satisfecha": cadena["estado"] == "satisfecha",
        "a": sum(e["coste_usd"] for e in antes),
        "b": None if primera else coste_despues,
        "tope_b_incompleto": not primera and cadena["estado"] == "tope" and coste_despues is not None,
        "tras_approve": coste_despues if primera else None,
        "rondas": len(cadena["veredictos"]),
        "revisora": {dominante(e) for e in efectivos if e["_fase"] == "revisoras"} - {None},
        "escalado": set() if primera else {dominante(e) for e in despues if e["_fase"] != "revisoras"} - {None},
    }


def medidas(obs):
    """p, a, b, umbral a/b, coste de la cascada y margen p - a/b de una muestra de cadenas."""
    p = sum(o["primera"] for o in obs) / len(obs)
    a = sum(o["a"] for o in obs) / len(obs)
    bs = [o["b"] for o in obs if o["b"] is not None]
    b = sum(bs) / len(bs) if bs else None
    umbral = a / b if b else None
    return {"p": p, "a_usd": a, "b_usd": b, "umbral": umbral,
            "coste_cascada_usd": None if b is None else a + (1 - p) * b,
            "p_menos_umbral": None if umbral is None else p - umbral}


def intervalos(obs, veces, azar):
    """Percentiles 2,5 y 97,5 por remuestreo de cadenas. Sin escalados en una muestra, no aporta b."""
    muestras = {}
    for _ in range(veces):
        for k, v in medidas(azar.choices(obs, k=len(obs))).items():
            if v is not None:
                muestras.setdefault(k, []).append(v)
    salida = {}
    for k, v in muestras.items():
        v.sort()
        salida[k] = [v[int(0.025 * (len(v) - 1))], v[int(0.975 * (len(v) - 1))]]
    return salida


def decidir(obs, m, iv, n_min):
    """Reglas del prerregistro, en su orden."""
    if len(obs) < n_min:
        return "inconcluyente", f"n={len(obs)} por debajo del mínimo prerregistrado {n_min}"
    if m["p"] == 0:
        return "no recomienda cascada", "siempre hubo que escalar (p = 0)"
    if m["b_usd"] is None:
        return "inconcluyente", "sin ningún escalado: b desconocido"
    if not any(o["escalado"] - {o["modelo"]} for o in obs):
        return "inconcluyente", "ningún escalado usó un modelo distinto del autor"
    if "p_menos_umbral" not in iv:
        return "inconcluyente", "ningún remuestreo contiene un escalado: sin intervalo"
    if iv["p_menos_umbral"][0] > 0:
        return "supera el umbral", "el intervalo de p - a/b queda por encima de 0"
    if iv["p_menos_umbral"][1] < 0:
        return "no recomienda cascada", "el intervalo de p - a/b queda por debajo de 0"
    return "inconcluyente", "el intervalo de p - a/b incluye el 0"


def calcular(trazas_dir, cadenas_dir, pre, hasta):
    cadenas = {p.stem: csc.leer_cadena(p) for p in sorted(cadenas_dir.glob("*.cadena"))}
    acum, huerfanas, malformadas, primera_traza = leer_trazas(trazas_dir, cadenas)
    excluidas = dict.fromkeys(("abiertas", "censuradas", "sin_veredicto", "coste_sin_medir",
                               "posteriores_a_hasta"), 0)
    celdas, limpias, satisfechas = {}, 0, 0
    for nombre, c in cadenas.items():
        if hasta and c["inicio"] and c["inicio"] > hasta:
            excluidas["posteriores_a_hasta"] += 1
        elif (nombre not in acum or c["inicio"] is None
              or (primera_traza and c["inicio"] < primera_traza)):
            excluidas["censuradas"] += 1
        elif c["estado"] == "abierta":
            excluidas["abiertas"] += 1
        elif not c["veredictos"]:
            excluidas["sin_veredicto"] += 1
        else:
            o = observar(c, acum[nombre])
            if o is None:
                excluidas["coste_sin_medir"] += 1
                continue
            limpias += 1
            satisfechas += o["satisfecha"]
            tipo = next((t for t, patron in pre["tipos"] if patron.search(nombre)), "sin tipo")
            celdas.setdefault((tipo, o["modelo"]), []).append(o)
    azar = random.Random(pre["semilla"])
    salida = []
    for (tipo, modelo), obs in sorted(celdas.items()):
        m = medidas(obs)
        iv = intervalos(obs, pre["remuestreos"], azar)
        decision, motivo = decidir(obs, m, iv, pre["n_min"])
        rondas = {}
        for o in obs:
            k = str(o["rondas"]) if o["rondas"] < 3 else "3+"
            rondas[k] = rondas.get(k, 0) + 1
        modelos_del_tipo = sum(1 for t, _ in celdas if t == tipo)
        tras = [o["tras_approve"] for o in obs if o["tras_approve"] is not None]
        salida.append({
            "tipo": tipo, "modelo": modelo, "n": len(obs),
            "con_hold": sum(not o["primera"] for o in obs),
            "escaladas": sum(o["b"] is not None for o in obs),
            "hold_sin_trabajo": sum(not o["primera"] and o["b"] is None for o in obs),
            "escalados_otro_modelo": sum(bool(o["escalado"] - {o["modelo"]}) for o in obs),
            "tope_b_incompleto": sum(o["tope_b_incompleto"] for o in obs),
            "tras_approve_cadenas": len(tras), "tras_approve_usd": sum(tras) if tras else None,
            "tasa_satisfaccion": sum(o["satisfecha"] for o in obs) / len(obs), **m,
            "intervalos": iv, "rondas": dict(sorted(rondas.items())),
            "modelos_revisora": sorted(set().union(*(o["revisora"] for o in obs))),
            "modelos_escalado": sorted(set().union(*(o["escalado"] for o in obs))),
            "no_inferioridad": ("no evaluable: sin cohorte comparadora" if modelos_del_tipo < 2 else
                                f"comparar tasas de satisfacción, margen {pre['margen_no_inferioridad']}"),
            "decision": decision, "motivo": motivo,
        })
    return {
        "cabecera": CABECERA,
        "prerregistro": {k: pre[k] for k in ("fecha", "sha256", "n_min", "remuestreos", "semilla",
                                             "margen_no_inferioridad")},
        "hasta": hasta.isoformat() if hasta else None,
        "cohorte": {"cadenas": limpias, "satisfechas": satisfechas},
        "excluidas": excluidas, "huerfanas": huerfanas, "malformadas": malformadas,
        "celdas": salida,
    }


def cifra(v, iv=None, sufijo=""):
    if v is None:
        return "sin dato"
    return f"{v:.2f}{sufijo}" + (f" [{iv[0]:.2f}; {iv[1]:.2f}]" if iv else "")


def texto(i):
    pre = i["prerregistro"]
    L = ["Experimento de cascada de modelos (SE-557 P2)"] + [f"  {c}" for c in i["cabecera"]]
    L += [f"Prerregistro: {pre['fecha']} · sha256 {pre['sha256']} · n mínimo {pre['n_min']}",
          f"Corte: {i['hasta'] or 'sin corte'}",
          f"Cohorte limpia: {i['cohorte']['cadenas']} cadenas, {i['cohorte']['satisfechas']} satisfechas",
          "Excluidas: " + " · ".join(f"{k.replace('_', ' ')} {v}" for k, v in i["excluidas"].items()),
          f"Trazas huérfanas: {i['huerfanas']} · líneas malformadas: {i['malformadas']}"]
    for c in i["celdas"]:
        iv = c["intervalos"]
        tras = f"{c['tras_approve_cadenas']} cadenas" + (
            f", {c['tras_approve_usd']:.2f} USD (fuera de a y b)" if c["tras_approve_cadenas"] else "")
        L += ["", f"{c['tipo']} · autora {c['modelo']} · n={c['n']} · escaladas {c['escaladas']} "
                  f"(con otro modelo {c['escalados_otro_modelo']}) · HOLD sin trabajo posterior "
                  f"{c['hold_sin_trabajo']}",
              f"  tras APPROVE inicial: {tras}",
              f"  en tope de rondas con b incompleto (cota inferior): {c['tope_b_incompleto']}",
              f"  p={cifra(c['p'], iv.get('p'))} · umbral a/b={cifra(c['umbral'], iv.get('umbral'))}",
              f"  a={cifra(c['a_usd'], iv.get('a_usd'), ' USD')} · b={cifra(c['b_usd'], iv.get('b_usd'), ' USD')}",
              f"  coste esperado de la cascada={cifra(c['coste_cascada_usd'], iv.get('coste_cascada_usd'), ' USD')}",
              f"  revisora: {', '.join(c['modelos_revisora']) or 'sin dato'} · escalado: "
              f"{', '.join(c['modelos_escalado']) or 'ninguno'} · veredictos por cadena: {c['rondas']}",
              f"  no inferioridad: {c['no_inferioridad']}",
              f"  decisión: {c['decision']} ({c['motivo']})"]
    return "\n".join(L)


def main(argv=None):
    ap = argparse.ArgumentParser(description="Cascada de modelos sobre cadenas reales (solo lectura).")
    ap.add_argument("--trazas", required=True, metavar="DIR")
    ap.add_argument("--cadenas", required=True, metavar="DIR")
    ap.add_argument("--prerregistro", required=True, metavar="JSON")
    ap.add_argument("--hasta", metavar="FECHA", help="solo cadenas iniciadas hasta FECHA ISO")
    ap.add_argument("--formato", choices=("texto", "json"), default="texto")
    a = ap.parse_args(argv)
    for opt, d in (("--trazas", a.trazas), ("--cadenas", a.cadenas)):
        if not Path(d).is_dir():
            print(f"csc-cascada: {opt}: directorio inexistente", file=sys.stderr)
            return 2
    try:
        pre = leer_prerregistro(a.prerregistro)
    except ValueError as e:
        print(f"csc-cascada: prerregistro no válido: {e}", file=sys.stderr)
        return 2
    try:
        hasta = csc.con_zona(datetime.fromisoformat(a.hasta)) if a.hasta else None
    except ValueError:
        print("csc-cascada: --hasta: fecha ISO no válida", file=sys.stderr)
        return 2
    inf = calcular(Path(a.trazas), Path(a.cadenas), pre, hasta)
    print(json.dumps(inf, indent=2, ensure_ascii=False) if a.formato == "json" else texto(inf))
    return 0


if __name__ == "__main__":
    sys.exit(main())
