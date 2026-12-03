#!/usr/bin/env python3
"""csc-cadenas.py — coste por contrato satisfecho (CSC) de las cadenas.

Calcula, a partir de las trazas `claude -p --output-format stream-json`
(`<cadena>-<fase>-<marca>.jsonl`) y de los libros de cadena (`<cadena>.cadena`),
cuánto cuesta de media cada cadena satisfecha.

  CSC = coste de TODAS las cadenas de la cohorte / cadenas con APPROVE

Solo lectura: no escribe en el repo ni en cúpulas. Python estándar.
Salvedades: el coste es el USD teórico que calcula el CLI (no una factura);
«satisfecha» es el APPROVE de una revisora modelo, no un merge ni un test
independiente.

Uso:
  csc-cadenas.py --trazas DIR --cadenas DIR [--desde [FECHA]] [--formato texto|json]

Salida: 0 con informe (también con CSC indefinido); 2 si falta un directorio.
"""
import argparse
import json
import re
import sys
from datetime import datetime
from pathlib import Path

NOMBRE_TRAZA = re.compile(r"^(?P<cadena>.+)-(?P<fase>maker|rev\d+|fix\d+)-(?P<marca>\d{8}T\d{6})\.jsonl$")
TOLERANCIA_USD = 1e-6
CAB_COSTE = "coste estimado por el CLI, no facturado"
CAB_SATISFACCION = "satisfacción = APPROVE de la revisora"
GRUPO_FASE = {"maker": "maker", "rev": "revisoras", "fix": "arreglos"}


def grupo_fase(fase):
    return GRUPO_FASE["maker" if fase == "maker" else fase[:3]]


def num(v):
    return float(v) if isinstance(v, (int, float)) and not isinstance(v, bool) else 0.0


def leer_traza(ruta):
    """Devuelve dict con resultados útiles, rechazados, malformadas y advertencias.

    `total_cost_usd` y `modelUsage` son ACUMULADOS por `session_id`: de cada sesión
    se toma el resultado de mayor coste y se suma entre sesiones. Un resultado sin
    `session_id` se trata como sesión propia. Todo `api_error` es un intento
    rechazado; el coste consumido antes del corte se informa aparte.
    """
    r = {"coste": 0.0, "modelos": {}, "tok_total": 0, "tok_cache": 0,
         "rechazados": 0, "coste_corte": 0.0, "resultados": 0, "malformadas": 0,
         "advertencias": []}
    utiles, cortes = {}, {}
    with open(ruta, encoding="utf-8", errors="replace") as fh:
        for n, linea in enumerate(fh, 1):
            linea = linea.strip()
            if not linea:
                continue
            try:
                d = json.loads(linea)
            except ValueError:
                r["malformadas"] += 1
                continue
            if not isinstance(d, dict) or d.get("type") != "result":
                continue
            r["resultados"] += 1
            total = num(d.get("total_cost_usd"))
            sid = d.get("session_id")
            clave = sid if isinstance(sid, str) and sid else ("anon", n)
            if d.get("terminal_reason") == "api_error":
                r["rechazados"] += 1
                if total > cortes.get(clave, 0.0):
                    cortes[clave] = total
                continue
            previo = utiles.get(clave)
            if previo is None or total >= previo[0]:
                utiles[clave] = (total, n, d)
    r["coste_corte"] = sum(cortes.values())
    for total, n, d in utiles.values():
        r["coste"] += total
        mu = d.get("modelUsage") if isinstance(d.get("modelUsage"), dict) else {}
        suma_mu = 0.0
        for modelo, u in mu.items():
            if not isinstance(u, dict):
                continue
            c = num(u.get("costUSD"))
            suma_mu += c
            r["modelos"][modelo] = r["modelos"].get(modelo, 0.0) + c
            cr = num(u.get("cacheReadInputTokens"))
            r["tok_cache"] += cr
            r["tok_total"] += cr + num(u.get("inputTokens")) + num(u.get("cacheCreationInputTokens"))
        if (mu or total > 0) and abs(total - suma_mu) > TOLERANCIA_USD:
            r["advertencias"].append(
                f"{ruta.name} línea {n}: total_cost_usd={total:.6f} "
                f"!= suma de modelUsage={suma_mu:.6f}")
    return r


def con_zona(dt):
    """Instante con zona: una marca ingenua se interpreta en la hora local."""
    return dt if dt.tzinfo else dt.astimezone()


def leer_cadena(ruta):
    """Estado e instante de inicio de un libro `<cadena>.cadena`."""
    inicio, aprobada, tope = None, False, False
    for linea in ruta.read_text(encoding="utf-8", errors="replace").splitlines():
        partes = linea.split(None, 2)
        if len(partes) < 2:
            continue
        ts, ev = partes[0], partes[1]
        if ev == "INICIO" and inicio is None:
            try:
                inicio = con_zona(datetime.fromisoformat(ts))
            except ValueError:
                pass
        elif ev == "APPROVE":
            aprobada = True
        elif ev == "TOPE_RONDAS":
            tope = True
    estado = "satisfecha" if aprobada else ("tope" if tope else "abierta")
    return {"inicio": inicio, "estado": estado}


def calcular(trazas_dir, cadenas_dir, desde):
    cadenas = {p.stem: leer_cadena(p) for p in sorted(cadenas_dir.glob("*.cadena"))}
    acum = {}  # cadena -> acumulados
    huerfanas, advertencias = [], []
    malformadas = sin_resultado = n_trazas = rechazados = 0
    coste_corte = 0.0
    marcas = []
    for p in sorted(trazas_dir.glob("*.jsonl")):
        n_trazas += 1
        t = leer_traza(p)
        malformadas += t["malformadas"]
        advertencias += t["advertencias"]
        rechazados += t["rechazados"]
        coste_corte += t["coste_corte"]
        if t["resultados"] == 0:
            sin_resultado += 1
        m = NOMBRE_TRAZA.match(p.name)
        if m:
            try:
                marcas.append(con_zona(datetime.strptime(m["marca"], "%Y%m%dT%H%M%S")))
            except ValueError:
                m = None  # marca con forma de fecha pero inválida: huérfana
        if not m or m["cadena"] not in cadenas:
            huerfanas.append({"fichero": p.name, "coste_usd": t["coste"]})
            continue
        a = acum.setdefault(m["cadena"], {"coste": 0.0, "fases": {}, "modelos": {},
                                          "tok_total": 0, "tok_cache": 0, "rechazados": 0})
        a["rechazados"] += t["rechazados"]
        a["coste"] += t["coste"]
        g = grupo_fase(m["fase"])
        a["fases"][g] = a["fases"].get(g, 0.0) + t["coste"]
        for k, v in t["modelos"].items():
            a["modelos"][k] = a["modelos"].get(k, 0.0) + v
        a["tok_total"] += t["tok_total"]
        a["tok_cache"] += t["tok_cache"]

    corte = None
    if desde == "primera-traza":
        corte = min(marcas) if marcas else None
    elif desde:
        corte = con_zona(datetime.fromisoformat(desde))

    cohorte, abiertas, excluidas, sin_inicio = [], [], 0, 0
    for nombre, a in sorted(acum.items()):
        c = cadenas[nombre]
        if corte and c["inicio"] is None:
            sin_inicio += 1  # no se puede decidir: queda dentro, pero se cuenta
        elif corte and c["inicio"] < corte:
            excluidas += 1
            continue
        if c["estado"] == "abierta":
            abiertas.append({"cadena": nombre, "coste_usd": a["coste"]})
        else:
            cohorte.append((nombre, c, a))

    por_fase = {"maker": 0.0, "revisoras": 0.0, "arreglos": 0.0}
    por_modelo, tok_total, tok_cache = {}, 0, 0
    coste = 0.0
    for _, _, a in cohorte:
        coste += a["coste"]
        for k, v in a["fases"].items():
            por_fase[k] += v
        for k, v in a["modelos"].items():
            por_modelo[k] = por_modelo.get(k, 0.0) + v
        tok_total += a["tok_total"]
        tok_cache += a["tok_cache"]
    rech_cohorte = sum(a["rechazados"] for _, _, a in cohorte)
    sat = sum(1 for _, c, _ in cohorte if c["estado"] == "satisfecha")
    return {
        "cabecera": [CAB_COSTE, CAB_SATISFACCION],
        "cohorte": {
            "cadenas": len(cohorte), "satisfechas": sat, "coste_usd": coste,
            "tasa_satisfaccion": (sat / len(cohorte)) if cohorte else None,
            "csc_usd": (coste / sat) if sat else None,
        },
        "abiertas": abiertas,
        "rechazados_por_limite": {"intentos": rechazados, "intentos_cohorte": rech_cohorte,
                                  "coste_usd": None, "coste_antes_corte_usd": coste_corte},
        "excluidas_censura_izquierda": excluidas,
        "sin_inicio_con_desde": sin_inicio,
        "huerfanas": huerfanas,
        "malformadas": malformadas,
        "advertencias": advertencias,
        "por_fase": por_fase,
        "por_modelo": por_modelo,
        "cache_leida": (tok_cache / tok_total) if tok_total else None,
        "trazas": n_trazas,
        "sin_resultado": sin_resultado,
    }


def texto(i):
    c = i["cohorte"]
    L = ["Coste por contrato satisfecho (CSC) de las cadenas",
         f"  {CAB_COSTE}", f"  {CAB_SATISFACCION}", ""]
    L.append(f"Trazas: {i['trazas']} · sin resultado: {i['sin_resultado']} · "
             f"líneas malformadas: {i['malformadas']}")
    L.append(f"Cohorte: {c['cadenas']} cadenas, {c['satisfechas']} satisfechas, "
             f"coste {c['coste_usd']:.2f} USD")
    tasa = "n/a" if c["tasa_satisfaccion"] is None else f"{100 * c['tasa_satisfaccion']:.1f} %"
    if c["csc_usd"] is None:
        L.append(f"CSC: indefinido (coste {c['coste_usd']:.2f} USD, tasa de satisfacción {tasa})")
    else:
        L.append(f"CSC: {c['csc_usd']:.2f} USD (tasa de satisfacción {tasa})")
    if i["sin_inicio_con_desde"]:
        L.append(f"Cadenas sin INICIO legible con --desde (dentro de la cohorte): {i['sin_inicio_con_desde']}")
    if i["excluidas_censura_izquierda"]:
        L.append(f"Excluidas por censura izquierda (--desde): {i['excluidas_censura_izquierda']}")
    L.append("Por fase (USD): " + " · ".join(f"{k} {v:.2f}" for k, v in i["por_fase"].items()))
    L.append("Por modelo (USD): " + (" · ".join(f"{k} {v:.2f}" for k, v in sorted(i["por_modelo"].items())) or "n/a"))
    L.append("Caché leída: " + ("n/a" if i["cache_leida"] is None else f"{100 * i['cache_leida']:.1f} % de los tokens de entrada"))
    r = i["rechazados_por_limite"]
    L.append(f"Intentos rechazados por límite (api_error): {r['intentos_cohorte']} de la cohorte, "
             f"{r['intentos']} global (incluye huérfanas y excluidas) · coste de los rechazados: no medido")
    L.append(f"Coste consumido antes del corte por límite (aparte, no entra en el CSC): "
             f"{r['coste_antes_corte_usd']:.2f} USD")
    if i["abiertas"]:
        L.append(f"Cadenas abiertas (fuera del denominador): {len(i['abiertas'])}")
        L += [f"  - {a['cadena']}: {a['coste_usd']:.2f} USD" for a in i["abiertas"]]
    if i["huerfanas"]:
        L.append(f"Trazas huérfanas (sin cadena conocida, no suman): {len(i['huerfanas'])}")
        L += [f"  - {h['fichero']}: {h['coste_usd']:.2f} USD" for h in i["huerfanas"]]
    for a in i["advertencias"]:
        L.append(f"ADVERTENCIA: {a}")
    return "\n".join(L)


def main(argv=None):
    ap = argparse.ArgumentParser(description="CSC de las cadenas a partir de las trazas (solo lectura).")
    ap.add_argument("--trazas", required=True, metavar="DIR", help="directorio de trazas *.jsonl")
    ap.add_argument("--cadenas", required=True, metavar="DIR", help="directorio de libros *.cadena")
    ap.add_argument("--desde", nargs="?", const="primera-traza", default=None, metavar="FECHA",
                    help="excluye cadenas iniciadas antes de FECHA ISO; sin valor, antes de la primera traza")
    ap.add_argument("--formato", choices=("texto", "json"), default="texto")
    a = ap.parse_args(argv)
    for opt, d in (("--trazas", a.trazas), ("--cadenas", a.cadenas)):
        if not Path(d).is_dir():
            print(f"csc-cadenas: {opt} {d}: directorio inexistente", file=sys.stderr)
            return 2
    if a.desde and a.desde != "primera-traza":
        try:
            datetime.fromisoformat(a.desde)
        except ValueError:
            print(f"csc-cadenas: --desde {a.desde}: fecha ISO no válida", file=sys.stderr)
            return 2
    inf = calcular(Path(a.trazas), Path(a.cadenas), a.desde)
    print(json.dumps(inf, indent=2, ensure_ascii=False) if a.formato == "json" else texto(inf))
    return 0


if __name__ == "__main__":
    sys.exit(main())
