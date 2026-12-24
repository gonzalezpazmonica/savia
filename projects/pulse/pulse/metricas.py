"""Métricas de ejecuciones derivadas solo del ledger (SE-518 S5, en parte; AC-26).

Cuentan sobre todo el registro: no dependen de la hora a la que se miran. Una
ejecución es un lanzamiento (`job_id`, `intento`). Solo salen cifras, nunca
identificadores ni textos (AC-27). Lo que no tiene el evento que lo sostiene es
`None` («sin datos»), nunca 0; con el ledger ilegible, aunque sea una línea, no
se calcula nada.
"""
import datetime as dt

from . import store


def _momento(ev):
    return dt.datetime.fromisoformat(ev["at"][:19])  # forma ya validada por el contrato; todo UTC


def _del_medio(valores):
    """Mediana en segundos enteros de una lista no vacía."""
    orden = sorted(valores)
    n = len(orden)
    return (orden[(n - 1) // 2] + orden[n // 2]) // 2


def calcular(estado_ledger, evs, rechazadas):
    """{"estado": "ok"|"sin_datos"|"ilegible", ...cifras}. Las duraciones van en segundos."""
    if estado_ledger == store.FALLIDA:
        return {"estado": "ilegible"}
    if rechazadas:
        return {"estado": "ilegible", "lineas": len(rechazadas)}
    inicios, fines = {}, {}
    for ev in evs:
        if ev["tipo"] == "job_started":
            inicios.setdefault((ev["job_id"], ev["intento"]), ev)
        elif ev["tipo"] == "job_finished":
            fines.setdefault((ev["job_id"], ev["intento"]), ev)  # el primer fin manda
    if not inicios and not fines:
        return {"estado": "sin_datos"}
    resultados = [ev["resultado"] for ev in fines.values()]

    def contar(resultado):
        return resultados.count(resultado) if fines else None

    duraciones = [int((_momento(fin) - _momento(inicios[k])).total_seconds())
                  for k, fin in fines.items() if k in inicios]
    duraciones = [d for d in duraciones if d >= 0]  # reloj retrasado: no es una duración
    return {
        "estado": "ok",
        "terminadas": len(fines) if fines else None,
        "bien": contar("ok"), "fallidas": contar("fallo"), "interrumpidas": contar("interrumpido"),
        "relanzamientos": len(inicios) - len({jid for jid, _ in inicios}) if inicios else None,
        "duracion_mediana_s": _del_medio(duraciones) if duraciones else None,
        "duracion_total_s": sum(duraciones) if duraciones else None,
    }
