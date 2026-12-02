#!/usr/bin/env python3
"""learning-autonomy-criterio.py — SE-497 S7, enmienda 2026-12-01 (decisión D4).

Nivel de autonomía L0-L3 por evidencia combinada, sin persona en cada caso y
sin ninguna cifra suelta. Lo invoca scripts/learning-autonomy.sh; no se usa solo.

Fuentes (fichero JSON de evidencia, cada una con su `as_of`):
  verdicts      veredictos ligados a SHA (`sha`, `verdict`, `severity`, `maker`, `reviewer`, `ts`)
  merges        `merged`, `regressions` (regresiones tras fusión en el área)
  tests         `coverage`, `mutation` (0-1)
  incidents     `items` con `ts` y `severity` (incidentes recogidos en memorias)
  p_consistent  `value` (0-1)

Reglas: fuente ausente, ilegible, vieja o con fecha futura → no cuenta y el nivel
que la exige no se alcanza (fail-closed). HOLD y regresiones se miden con la cota
superior de Wilson al 95 %, así que n pequeño nunca basta. Entrar en un nivel pide
más que mantenerlo (histéresis); se sube un escalón por evaluación y con
permanencia mínima; se baja de inmediato. El nivel es informativo: no concede
permisos ni sustituye a ningún gate de fusión o de autonomous-safety.
"""
import datetime as dt
import json
import math
import os
import re
import sys
import tempfile

LEVELS = ("L0", "L1", "L2", "L3")
Z = 1.96                 # Wilson 95 %
SKEW_S = 300             # tolerancia de reloj para fechas futuras
WINDOW_DAYS = 30         # ventana de veredictos e incidentes
STATE_TTL_DAYS = 30      # estado sin evaluar más de esto se ignora
MAX_AGE_DAYS = {"verdicts": 7, "merges": 7, "tests": 14, "incidents": 7, "p_consistent": 14}
REQUIRED = {1: ("verdicts",), 2: tuple(MAX_AGE_DAYS), 3: tuple(MAX_AGE_DAYS)}
DWELL_DAYS = {1: 0, 2: 1, 3: 14}   # permanencia mínima en el nivel anterior
N_MIN = {1: 5, 2: 5, 3: 5}         # veredictos independientes mínimos (Wilson impone más en L2/L3)
# (entrar, mantener) por nivel; hold/regr son cotas Wilson máximas, el resto mínimos
TH = {
    1: {"hold": (0.50, 0.55)},
    2: {"hold": (0.25, 0.30), "regr": (0.45, 0.50), "coverage": (0.70, 0.65),
        "mutation": (0.70, 0.65), "p": (0.70, 0.65), "incidents": (1, 1)},
    3: {"hold": (0.10, 0.12), "regr": (0.20, 0.25), "coverage": (0.80, 0.75),
        "mutation": (0.85, 0.80), "p": (0.85, 0.80), "incidents": (0, 0)},
}
SHA_RE = re.compile(r"^[0-9a-f]{7,40}$")
HOLD_MINOR = ("P2", "P3")   # cualquier otra severidad en un HOLD cuenta como P0/P1
INC_MINOR = ("P1", "P2", "P3")   # cualquier otra severidad en un incidente cuenta como P0


def norm_id(v):
    """Identidad comparable (sin espacios ni mayúsculas); '' si no es una cadena útil."""
    return v.strip().lower() if isinstance(v, str) else ""


def parse_ts(v):
    if not isinstance(v, str):
        return None
    try:
        t = dt.datetime.fromisoformat(v.replace("Z", "+00:00"))
    except ValueError:
        return None
    return t if t.tzinfo else None


def iso(t):
    return t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def wilson_upper(k, n):
    if n <= 0:
        return 1.0
    p = k / n
    d = 1 + Z * Z / n
    return (p + Z * Z / (2 * n) + Z * math.sqrt(p * (1 - p) / n + Z * Z / (4 * n * n))) / d


def num01(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and 0 <= v <= 1


def load_json(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def verdict_ok(it, now):
    """Ítem de veredicto legible: SHA, veredicto, maker, reviewer y fecha no futura."""
    if not isinstance(it, dict):
        return False
    sha, t = it.get("sha"), parse_ts(it.get("ts"))
    # sin maker no se puede verificar que la revisora sea otra persona
    return (isinstance(sha, str) and SHA_RE.match(sha) is not None
            and it.get("verdict") in ("APPROVE", "HOLD")
            and norm_id(it.get("maker")) != "" and norm_id(it.get("reviewer")) != ""
            and t is not None and (now - t).total_seconds() >= -SKEW_S)


def in_window(ts, now):
    t = parse_ts(ts)
    return t is not None and -SKEW_S <= (now - t).total_seconds() <= WINDOW_DAYS * 86400


def assess(ev, now):
    """Devuelve (estado por fuente, métricas) a partir del documento de evidencia."""
    sources, m = {}, {}
    ev = ev if isinstance(ev, dict) else {}
    for name, max_age in MAX_AGE_DAYS.items():
        src = ev.get(name)
        if src is None:
            sources[name] = {"status": "missing"}
            continue
        t = parse_ts(src.get("as_of")) if isinstance(src, dict) else None
        if t is None:
            sources[name] = {"status": "unreadable"}
            continue
        age = (now - t).total_seconds() / 86400
        st = "future" if age * 86400 < -SKEW_S else ("stale" if age > max_age else "ok")
        sources[name] = {"status": st, "age_days": round(age, 2)}
    ok = lambda n: sources[n]["status"] == "ok"
    if ok("verdicts"):
        items = ev["verdicts"].get("items")
        # un ítem mal formado invalida la fuente: descartarlo en silencio quitaría
        # un HOLD de n y de k a la vez y bajaría la tasa de HOLD (fail-open)
        if isinstance(items, list) and all(verdict_ok(i, now) for i in items):
            latest = {}
            for it in items:
                if not in_window(it["ts"], now):
                    continue
                # la autorrevisión solo descarta APPROVE: un HOLD propio sigue siendo evidencia negativa
                if it["verdict"] == "APPROVE" and norm_id(it["reviewer"]) == norm_id(it["maker"]):
                    continue
                sha = it["sha"]
                if sha not in latest or parse_ts(it["ts"]) >= parse_ts(latest[sha]["ts"]):
                    latest[sha] = it
            n = len(latest)
            # fail-closed: un HOLD solo es menor si declara exactamente P2 o P3
            k = sum(1 for it in latest.values() if it["verdict"] == "HOLD" and it.get("severity") not in HOLD_MINOR)
            m.update(verdicts_independent=n, hold_p01=k, hold_wilson=round(wilson_upper(k, n), 4))
        else:
            sources["verdicts"]["status"] = "unreadable"
    if ok("merges"):
        mg, rg = ev["merges"].get("merged"), ev["merges"].get("regressions")
        if all(isinstance(x, int) and not isinstance(x, bool) for x in (mg, rg)) and 0 <= rg <= mg:
            m.update(merged=mg, regressions=rg, regr_wilson=round(wilson_upper(rg, mg), 4))
        else:
            sources["merges"]["status"] = "unreadable"
    if ok("tests"):
        cov, mut = ev["tests"].get("coverage"), ev["tests"].get("mutation")
        if num01(cov) and num01(mut):
            m.update(coverage=cov, mutation=mut)
        else:
            sources["tests"]["status"] = "unreadable"
    if ok("incidents"):
        items = ev["incidents"].get("items")
        # un ítem sin fecha legible o con fecha futura invalida la fuente: no se descarta en silencio
        if isinstance(items, list) and all(
                isinstance(i, dict) and parse_ts(i.get("ts")) is not None
                and (now - parse_ts(i["ts"])).total_seconds() >= -SKEW_S for i in items):
            rec = [i for i in items if in_window(i["ts"], now)]
            # fail-closed: un incidente solo es no-P0 si declara exactamente P1, P2 o P3
            m.update(incidents_30d=len(rec), incidents_p0_30d=sum(1 for i in rec if i.get("severity") not in INC_MINOR))
        else:
            sources["incidents"]["status"] = "unreadable"
    if ok("p_consistent"):
        v = ev["p_consistent"].get("value")
        if num01(v):
            m["p_consistent"] = v
        else:
            sources["p_consistent"]["status"] = "unreadable"
    return sources, m


def meets(level, mode, sources, m):
    """Lista de motivos por los que `level` no se cumple (vacía = se cumple)."""
    i = 0 if mode == "entry" else 1
    why = [f"{s}: {sources[s]['status']}" for s in REQUIRED[level] if sources[s]["status"] != "ok"]
    if why:
        return why
    th = TH[level]
    if m["verdicts_independent"] < N_MIN[level]:
        why.append(f"verdicts: {m['verdicts_independent']} independientes < {N_MIN[level]}")
    if m["hold_wilson"] > th["hold"][i]:
        why.append(f"hold P0/P1 Wilson {m['hold_wilson']} > {th['hold'][i]}")
    if level >= 2:
        if m["regr_wilson"] > th["regr"][i]:
            why.append(f"regresiones Wilson {m['regr_wilson']} > {th['regr'][i]}")
        for key, lab in (("coverage", "cobertura"), ("mutation", "mutación"), ("p", "p_consistent")):
            v = m["p_consistent"] if key == "p" else m[key]
            if v < th[key][i]:
                why.append(f"tests/{lab} {v} < {th[key][i]}" if key != "p" else f"{lab} {v} < {th[key][i]}")
        if m["incidents_p0_30d"] > 0 or m["incidents_30d"] > th["incidents"][i]:
            why.append(f"incidents: {m['incidents_30d']} en 30 días ({m['incidents_p0_30d']} P0)")
    return why


def read_state(path, now):
    st = load_json(path) if path else None
    if not isinstance(st, dict) or st.get("level") not in LEVELS:
        return 0, None
    since, ev_at = parse_ts(st.get("since")), parse_ts(st.get("evaluated_at"))
    if since is None or ev_at is None or since > now or ev_at > now:
        return 0, None
    if (now - ev_at).total_seconds() > STATE_TTL_DAYS * 86400:
        return 0, None
    return LEVELS.index(st["level"]), since


def decide(ev, now, state_path):
    sources, m = assess(ev, now)
    cur, since = read_state(state_path, now)
    reasons = []
    new = 0
    for lv in range(1, cur + 1):                 # mantener: criterios de permanencia
        why = meets(lv, "keep", sources, m)
        if why:
            reasons += [f"L{lv} (mantener): {w}" for w in why]
            break
        new = lv
    if new == cur and cur < 3:                   # subir: un escalón, criterios de entrada
        lv = cur + 1
        why = meets(lv, "entry", sources, m)
        dwell = (now - since).total_seconds() / 86400 if since else 0.0
        if not why and DWELL_DAYS[lv] and dwell < DWELL_DAYS[lv]:
            why = [f"permanencia en L{cur} {dwell:.2f} días < {DWELL_DAYS[lv]}"]
        if why:
            reasons += [f"L{lv} (entrar): {w}" for w in why]
        else:
            new = lv
    if state_path:
        new_since = since if (new == cur and since) else now
        body = {"level": LEVELS[new], "since": iso(new_since), "evaluated_at": iso(now)}
        d = os.path.dirname(os.path.abspath(state_path))
        try:
            fd, tmp = tempfile.mkstemp(dir=d, prefix=".autonomy-state.")
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(body, f)
            os.replace(tmp, state_path)
        except OSError as e:
            reasons.append(f"estado no guardado: {e.strerror}")
    return {"criterion": "evidence", "allowed": LEVELS[new], "previous": LEVELS[cur],
            "sources": sources, "metrics": m, "reasons": reasons}


def main(argv):
    if len(argv) != 3:
        print("uso: learning-autonomy-criterio.py <evidencia.json> <estado.json|''> <now-iso>", file=sys.stderr)
        return 2
    now = parse_ts(argv[2])
    if now is None:
        print(f"ERROR: --now no es una fecha ISO 8601 con zona: {argv[2]}", file=sys.stderr)
        return 2
    out = decide(load_json(argv[0]), now, argv[1] or None)
    print(json.dumps(out, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
