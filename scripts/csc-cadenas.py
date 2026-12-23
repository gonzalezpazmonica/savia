#!/usr/bin/env python3
"""csc-cadenas.py — coste por contrato satisfecho (CSC) de las cadenas.

Calcula, a partir de las trazas `claude -p --output-format stream-json`
(`<cadena>-<fase>-<marca>.jsonl`) y de los libros de cadena (`<cadena>.cadena`),
cuánto cuesta de media cada cadena satisfecha.

  CSC = coste de TODAS las cadenas de la cohorte / cadenas con APPROVE

Solo lectura: no escribe en el repo ni en cúpulas. Python estándar.
SE-557: cada cifra lleva procedencia (estimado | contrastado | desconocido). Un coste que
no se pudo medir es nulo, nunca 0; una suma con desconocidos es «mínimo conocido (k sin
medir)». Una corrección (campo `corrige` = session_id del original) sustituye al original
en la suma sin modificarlo. `contrastado` queda reservado hasta que haya un contador con el
que cotejar; hoy solo se emiten `estimado` y `desconocido`.
Aviso por trabajo (modo aviso, nunca corta): --umbral-trabajo USD o SAVIA_COSTE_AVISO_USD.
Salvedades: el coste es el USD teórico que calcula el CLI (no una factura);
«satisfecha» es el APPROVE de una revisora modelo, no un merge ni un test
independiente.

Uso:
  csc-cadenas.py --trazas DIR --cadenas DIR [--desde [FECHA]] [--formato texto|json]
                   [--umbral-trabajo USD]

Salida: 0 con informe (también con CSC indefinido o con avisos); 2 si falta un directorio
o el umbral no es válido.
"""
import argparse
import json
import math
import os
import re
import sys
from datetime import datetime
from pathlib import Path

NOMBRE_TRAZA = re.compile(r"^(?P<cadena>.+)-(?P<fase>maker|rev\d+|fix\d+)-(?P<marca>\d{8}T\d{6})\.jsonl$")
TOLERANCIA_USD = 1e-6
CAB_COSTE = "coste estimado por el CLI, no facturado"
CAB_SATISFACCION = "satisfacción = APPROVE de la revisora"
PROCEDENCIAS = ("estimado", "contrastado", "desconocido")  # conjunto cerrado
ENV_UMBRAL = "SAVIA_COSTE_AVISO_USD"
CAB_PROCEDENCIA = "procedencia: estimado (CLI) | contrastado (contador) | desconocido (sin dato, nunca 0)"
GRUPO_FASE = {"maker": "maker", "rev": "revisoras", "fix": "arreglos"}


def grupo_fase(fase):
    return GRUPO_FASE["maker" if fase == "maker" else fase[:3]]


CAMPOS_TOKENS = ("inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens")


def coste_valido(v):
    """Un coste medido es un número finito y no negativo; NaN, infinito o negativo es desconocido."""
    return (isinstance(v, (int, float)) and not isinstance(v, bool)
            and math.isfinite(v) and v >= 0)


def num(v):
    return float(v) if coste_valido(v) else 0.0


def leer_traza(ruta):
    """Devuelve dict con resultados útiles, rechazados, malformadas y advertencias.

    `total_cost_usd` y `modelUsage` son ACUMULADOS por `session_id`: de cada sesión
    se toma el resultado de mayor coste y se suma entre sesiones. Un resultado sin
    `session_id` se trata como sesión propia. Todo `api_error` es un intento
    rechazado; el coste consumido antes del corte se informa aparte.
    """
    r = {"coste": 0.0, "modelos": {}, "tok_total": 0, "tok_cache": 0,
         "rechazados": 0, "coste_corte": 0.0, "resultados": 0, "malformadas": 0,
         "advertencias": [], "elementos": []}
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
    for total, n, d in sorted(utiles.values(), key=lambda t: t[1]):
        mu = d.get("modelUsage") if isinstance(d.get("modelUsage"), dict) else {}
        # Medido solo si total_cost_usd es numérico y modelUsage trae algún modelo con tokens;
        # cualquier otro caso es desconocido, nunca 0 ni estimado (AC-6).
        crudo = d.get("total_cost_usd")
        medido = (coste_valido(crudo)
                  and any(isinstance(u, dict) and any(num(u.get(k)) > 0 for k in CAMPOS_TOKENS)
                          for u in mu.values()))
        if medido:
            r["coste"] += total
        sid = d.get("session_id")
        corrige = d.get("corrige")
        el = {"sid": sid if isinstance(sid, str) and sid else None,
              "coste_usd": total if medido else None,
              "procedencia": "estimado" if medido else "desconocido"}
        if not medido:
            el["motivo"] = "no medido"
        if isinstance(corrige, str) and corrige:
            el["corrige"] = corrige
        el["_modelos"], el["_tok_total"], el["_tok_cache"] = {}, 0, 0
        r["elementos"].append(el)
        suma_mu = 0.0
        for modelo, u in mu.items():
            if not isinstance(u, dict):
                continue
            c = num(u.get("costUSD"))
            suma_mu += c
            r["modelos"][modelo] = r["modelos"].get(modelo, 0.0) + c
            el["_modelos"][modelo] = el["_modelos"].get(modelo, 0.0) + c
            cr = num(u.get("cacheReadInputTokens"))
            ent = cr + num(u.get("inputTokens")) + num(u.get("cacheCreationInputTokens"))
            r["tok_cache"] += cr
            r["tok_total"] += ent
            el["_tok_cache"] += cr
            el["_tok_total"] += ent
        if (mu or total > 0) and abs(total - suma_mu) > TOLERANCIA_USD:
            r["advertencias"].append(
                f"{ruta.name} línea {n}: total_cost_usd={total:.6f} "
                f"!= suma de modelUsage={suma_mu:.6f}")
    if not utiles:  # ni un resultado útil: el coste de esta traza no se midió
        r["elementos"].append({"sid": None, "coste_usd": None, "procedencia": "desconocido",
                               "motivo": "no medido" if r["rechazados"] else "sin resultado",
                               "_modelos": {}, "_tok_total": 0, "_tok_cache": 0})
    return r


def con_zona(dt):
    """Instante con zona: una marca ingenua se interpreta en la hora local."""
    return dt if dt.tzinfo else dt.astimezone()


def leer_cadena(ruta):
    """Estado, instante de inicio y veredictos de un libro `<cadena>.cadena`."""
    inicio, aprobada, tope, veredictos = None, False, False, []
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
        if ev in ("APPROVE", "HOLD"):
            try:
                veredictos.append((con_zona(datetime.fromisoformat(ts)), ev))
            except ValueError:
                pass
    estado = "satisfecha" if aprobada else ("tope" if tope else "abierta")
    return {"inicio": inicio, "estado": estado, "veredictos": veredictos}


def resumir(elementos):
    """Suma efectiva con procedencia. Una corrección sustituye al original, que no se toca.

    Devuelve el resumen y la lista de elementos efectivos. Coste nulo si nada se midió.
    """
    corregidos = {}
    for e in elementos:
        if e.get("corrige") and e.get("sid") and e["corrige"] != e["sid"]:
            corregidos[e["corrige"]] = e["sid"]
    for e in elementos:
        if e.get("sid") in corregidos:
            e["reemplazado_por"] = corregidos[e["sid"]]
    efectivos = [e for e in elementos if "reemplazado_por" not in e]
    conocidos = [e["coste_usd"] for e in efectivos if e["coste_usd"] is not None]
    k = len(efectivos) - len(conocidos)
    procs = sorted({e["procedencia"] for e in efectivos}, key=PROCEDENCIAS.index)
    return {
        "coste_usd": sum(conocidos) if conocidos else None,
        "procedencia": procs,
        "sin_medir": k,
        # Sin elementos efectivos (libro sin trazas, correcciones cíclicas) no hay nada medido:
        # «total» sería afirmar una suma que no existe.
        "rotulo_coste": ("no medido" if not efectivos
                         else "total" if k == 0 else f"mínimo conocido ({k} sin medir)"),
    }, efectivos


def limpio(e):
    return {k: v for k, v in e.items() if not k.startswith("_")}


def semana(dt):
    if dt is None:
        return "sin-fecha"
    y, w, _ = dt.isocalendar()
    return f"{y}-W{w:02d}"


def calcular(trazas_dir, cadenas_dir, desde, umbral=None):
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
            conocido = [e["coste_usd"] for e in t["elementos"] if e["coste_usd"] is not None]
            huerfanas.append({"fichero": p.name, "coste_usd": sum(conocido) if conocido else None})
            continue
        a = acum.setdefault(m["cadena"], {"elementos": [], "rechazados": 0})
        a["rechazados"] += t["rechazados"]
        for e in t["elementos"]:
            e["fichero"], e["_fase"] = p.name, grupo_fase(m["fase"])
            a["elementos"].append(e)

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
        a["resumen"], a["efectivos"] = resumir(a["elementos"])
        if c["estado"] == "abierta":
            abiertas.append({"cadena": nombre, **a["resumen"]})
        else:
            cohorte.append((nombre, c, a))

    por_fase = {"maker": 0.0, "revisoras": 0.0, "arreglos": 0.0}
    por_modelo, tok_total, tok_cache = {}, 0, 0
    todos, semanas, salida_cadenas = [], {}, []
    for nombre, c, a in cohorte:
        todos += a["efectivos"]
        semanas.setdefault(semana(c["inicio"]), []).extend(a["efectivos"])
        for e in a["efectivos"]:
            if e["coste_usd"] is not None:
                por_fase[e["_fase"]] += e["coste_usd"]
            for k, v in e["_modelos"].items():
                por_modelo[k] = por_modelo.get(k, 0.0) + v
            tok_total += e["_tok_total"]
            tok_cache += e["_tok_cache"]
        salida_cadenas.append({"cadena": nombre, "estado": c["estado"], **a["resumen"],
                               "elementos": [limpio(e) for e in a["elementos"]]})
    res, _ = resumir(todos)
    coste = res["coste_usd"]
    rech_cohorte = sum(a["rechazados"] for _, _, a in cohorte)
    sat = sum(1 for _, c, _ in cohorte if c["estado"] == "satisfecha")
    por_semana = {k: resumir(v)[0] | {"cadenas": sum(1 for n, c, _ in cohorte if semana(c["inicio"]) == k)}
                  for k, v in sorted(semanas.items())}
    avisos = []
    if umbral is not None:  # modo aviso: informa; nunca corta ni cambia el resto del informe
        for x in salida_cadenas + abiertas:
            if x["coste_usd"] is not None and x["coste_usd"] > umbral:
                avisos.append({"cadena": x["cadena"], "coste_usd": x["coste_usd"],
                               "rotulo_coste": x["rotulo_coste"], "umbral_usd": umbral})
    return {
        "cabecera": [CAB_COSTE, CAB_SATISFACCION, CAB_PROCEDENCIA],
        "cohorte": {
            "cadenas": len(cohorte), "satisfechas": sat, "coste_usd": coste,
            "procedencia": res["procedencia"], "sin_medir": res["sin_medir"],
            "rotulo_coste": res["rotulo_coste"],
            "tasa_satisfaccion": (sat / len(cohorte)) if cohorte else None,
            "csc_usd": (coste / sat) if (sat and coste is not None) else None,
        },
        "cadenas": salida_cadenas,
        "por_semana": por_semana,
        "umbral_trabajo_usd": umbral,
        "avisos_umbral": avisos,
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


def usd(v):
    return "sin dato" if v is None else f"{v:.2f} USD"


def texto(i):
    c = i["cohorte"]
    L = ["Coste por contrato satisfecho (CSC) de las cadenas",
         f"  {CAB_COSTE}", f"  {CAB_SATISFACCION}", f"  {CAB_PROCEDENCIA}", ""]
    L.append(f"Trazas: {i['trazas']} · sin resultado: {i['sin_resultado']} · "
             f"líneas malformadas: {i['malformadas']}")
    L.append(f"Cohorte: {c['cadenas']} cadenas, {c['satisfechas']} satisfechas, "
             f"coste {usd(c['coste_usd'])} [{c['rotulo_coste']}; procedencia: "
             f"{', '.join(c['procedencia']) or 'ninguna'}]")
    tasa = "n/a" if c["tasa_satisfaccion"] is None else f"{100 * c['tasa_satisfaccion']:.1f} %"
    if c["csc_usd"] is None:
        L.append(f"CSC: indefinido (coste {usd(c['coste_usd'])}, tasa de satisfacción {tasa})")
    else:
        L.append(f"CSC: {c['csc_usd']:.2f} USD {c['rotulo_coste']} (tasa de satisfacción {tasa})")
    if i["por_semana"]:
        L.append("Por semana (ISO):")
        L += [f"  {k}: {w['cadenas']} cadenas · {usd(w['coste_usd'])} [{w['rotulo_coste']}]"
              for k, w in i["por_semana"].items()]
    if i["sin_inicio_con_desde"]:
        L.append(f"Cadenas sin INICIO legible con --desde (dentro de la cohorte): {i['sin_inicio_con_desde']}")
    if i["excluidas_censura_izquierda"]:
        L.append(f"Excluidas por censura izquierda (--desde): {i['excluidas_censura_izquierda']}")
    L.append("Por fase (USD, solo medido): " + " · ".join(f"{k} {v:.2f}" for k, v in i["por_fase"].items()))
    L.append("Por modelo (USD): " + (" · ".join(f"{k} {v:.2f}" for k, v in sorted(i["por_modelo"].items())) or "n/a"))
    L.append("Caché leída: " + ("n/a" if i["cache_leida"] is None else f"{100 * i['cache_leida']:.1f} % de los tokens de entrada"))
    r = i["rechazados_por_limite"]
    L.append(f"Intentos rechazados por límite (api_error): {r['intentos_cohorte']} de la cohorte, "
             f"{r['intentos']} global (incluye huérfanas y excluidas) · coste de los rechazados: no medido")
    L.append(f"Coste consumido antes del corte por límite (aparte, no entra en el CSC): "
             f"{r['coste_antes_corte_usd']:.2f} USD")
    if i["abiertas"]:
        L.append(f"Cadenas abiertas (fuera del denominador): {len(i['abiertas'])}")
        L += [f"  - {a['cadena']}: {usd(a['coste_usd'])} [{a['rotulo_coste']}]" for a in i["abiertas"]]
    if i["huerfanas"]:
        L.append(f"Trazas huérfanas (sin cadena conocida, no suman): {len(i['huerfanas'])}")
        L += [f"  - {h['fichero']}: {usd(h['coste_usd'])}" for h in i["huerfanas"]]
    for a in i["avisos_umbral"]:
        L.append(f"AVISO: el trabajo {a['cadena']} lleva {a['coste_usd']:.2f} USD "
                 f"[{a['rotulo_coste']}], por encima del umbral {a['umbral_usd']:.2f} USD (solo aviso, no corta)")
    for a in i["advertencias"]:
        L.append(f"ADVERTENCIA: {a}")
    return "\n".join(L)


def main(argv=None):
    ap = argparse.ArgumentParser(description="CSC de las cadenas a partir de las trazas (solo lectura).")
    ap.add_argument("--trazas", required=True, metavar="DIR", help="directorio de trazas *.jsonl")
    ap.add_argument("--cadenas", required=True, metavar="DIR", help="directorio de libros *.cadena")
    ap.add_argument("--desde", nargs="?", const="primera-traza", default=None, metavar="FECHA",
                    help="excluye cadenas iniciadas antes de FECHA ISO; sin valor, antes de la primera traza")
    ap.add_argument("--umbral-trabajo", metavar="USD", default=None,
                    help=f"avisa de cada trabajo (cadena) cuyo coste conocido supere USD; "
                         f"por defecto ${ENV_UMBRAL}; solo aviso, no corta nada")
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
    crudo = a.umbral_trabajo if a.umbral_trabajo is not None else os.environ.get(ENV_UMBRAL)
    umbral = None
    if crudo not in (None, ""):
        try:
            umbral = float(crudo)
        except ValueError:
            umbral = float("nan")
        if not math.isfinite(umbral) or umbral < 0:
            print(f"csc-cadenas: umbral {crudo!r}: debe ser un número USD >= 0", file=sys.stderr)
            return 2
    inf = calcular(Path(a.trazas), Path(a.cadenas), a.desde, umbral)
    print(json.dumps(inf, indent=2, ensure_ascii=False) if a.formato == "json" else texto(inf))
    return 0


if __name__ == "__main__":
    sys.exit(main())
