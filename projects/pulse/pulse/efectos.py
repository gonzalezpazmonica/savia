"""Lo que el guard de efectos bloqueó sin nadie delante, al aviso de la mañana (SE-508 escena 2).

El guard previo de MCP y web (SE-508) deja una línea por decisión en
`output/mcp-effect-guard/decisions.jsonl` de cada copia de trabajo. Aquí solo se
lee: los rechazos (`deny`) de ejecuciones sin persona de las últimas 24 h se
publican como una petición `PENDIENTE_MANANA`.

El registro lo escriben procesos ajenos a Pulse: ningún texto libre suyo pasa al
aviso. Las frases se componen aquí a partir de conjuntos cerrados y del sitio web,
solo si tiene forma de nombre de sitio. Fail-closed: un registro que no se puede
leer es una petición («no sé si se bloqueó algo»), nunca «nada bloqueado».

Rutas: `PULSE_EFECTOS_REGISTRO` (separadas por `:`); sin ella, la copia principal
del repositorio de Pulse y todas sus copias de trabajo (worktrees).
"""
import datetime as dt
import hashlib
import json
import os
import re
import stat

from . import SCHEMA_VERSION, backup, events, store

ENV_REGISTRO = "PULSE_EFECTOS_REGISTRO"
REGISTRO = os.path.join("output", "mcp-effect-guard", "decisions.jsonl")
VENTANA = dt.timedelta(hours=24)
MARGEN = dt.timedelta(minutes=5)  # una fecha más adelantada que esto no es un reloj impreciso: no se cree
MEMORIA = "efectos.json"  # qué bloqueos iban en cada aviso: lo acusado no se repite
MAX_BYTES = 1024 * 1024  # solo la cola: el registro crece sin rotación
PREFIJO = "efectos-"
MAX_SITIOS = 3
_SITIO = re.compile(r"[a-z0-9.-]{1,80}")
_ID_TS = "%Y%m%dT%H%M%SZ"
# clase del guard → (singular, plural)
_CLASES = {"write": ("escritura por MCP", "escrituras por MCP"),
           "unknown": ("herramienta sin clasificar", "herramientas sin clasificar"),
           "websearch": ("búsqueda web", "búsquedas web")}
_OTRA = ("llamada que no se pudo comprobar", "llamadas que no se pudieron comprobar")
_SITIO_SOLO = {"outside": "se bloqueó una web fuera de tu lista: %s",
               "listed_with_data": "se bloqueó una web de tu lista con datos en la dirección: %s"}


def _leer(path):
    """Primera línea de un fichero pequeño de git, o None."""
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.readline(4096).strip() or None
    except (OSError, UnicodeDecodeError):
        return None


def rutas(env=None, base=None, fallos=None):
    """Registros a mirar: los de `PULSE_EFECTOS_REGISTRO`, o los de la copia principal y sus worktrees.

    Si no se puede listar los worktrees, se anota en `fallos` y se devuelve lo que sí se sabe.
    """
    env = os.environ if env is None else env
    propias = [p for p in (env.get(ENV_REGISTRO) or "").split(os.pathsep) if p]
    if propias:
        return propias
    base = base or os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
    git = os.path.join(base, ".git")
    if os.path.isfile(git):  # worktree: «gitdir: …/.git/worktrees/x», y su commondir lleva al .git principal
        linea = _leer(git) or ""
        meta = os.path.join(base, linea[len("gitdir:"):].strip()) if linea.startswith("gitdir:") else ""
        comun = _leer(os.path.join(meta, "commondir")) if meta else None
        git = os.path.normpath(os.path.join(meta, comun)) if comun else ""
    copias = [base]
    if git and os.path.isdir(git):
        if os.path.basename(git) == ".git":
            copias.append(os.path.dirname(git))
        metas = os.path.join(git, "worktrees")
        try:
            nombres = sorted(os.listdir(metas))
        except (FileNotFoundError, NotADirectoryError):
            nombres = []
        except OSError:
            nombres = []
            if fallos is not None:
                fallos.append(metas)
        for nombre in nombres:
            destino = _leer(os.path.join(metas, nombre, "gitdir"))
            if destino:
                copias.append(os.path.dirname(destino))
    return [os.path.join(c, REGISTRO) for c in dict.fromkeys(os.path.realpath(c) for c in copias)]


def _cola(path, desde):
    """(bytes, recortado) del final del registro; None si no existe o no se ha tocado en la ventana.

    Ilegible, enlace, fichero especial o de otra persona: OSError.
    """
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, "rb") as fh:
        st = os.fstat(fh.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid():
            raise OSError("no es un fichero normal propio")
        if st.st_mtime < desde.timestamp():
            return None
        recortado = st.st_size > MAX_BYTES
        if recortado:
            fh.seek(st.st_size - MAX_BYTES)
            fh.readline()  # primera línea a medias
        return fh.read(MAX_BYTES), recortado


def _entrada(linea):
    """(momento, registro) de una línea válida, o None."""
    try:
        e = json.loads(linea.decode("utf-8"))
        at = store.parse_ts(e["ts"])
    except (ValueError, TypeError, KeyError, UnicodeDecodeError, RecursionError):
        return None
    if not isinstance(e.get("autonomous"), bool) or not isinstance(e.get("decision"), str) \
            or not isinstance(e.get("class"), str):
        return None
    return at, e


def leer_bloqueos(paths, ahora):
    """(bloqueos [(momento, registro)] ordenados, líneas ilegibles, ficheros ilegibles, recortado)."""
    desde = ahora - VENTANA
    bloqueos, lineas, ficheros, recortado = [], 0, 0, False
    repetidas = {}
    for path in paths:
        try:
            leido = _cola(path, desde)
        except OSError:
            ficheros += 1
            continue
        if leido is None:
            continue
        sueltas, primera = 0, None  # ilegibles a la espera de saber si son recientes
        for linea in leido[0].split(b"\n"):
            if not linea.strip():
                continue
            par = _entrada(linea)
            if par is None or par[0] > ahora + MARGEN:
                sueltas += 1
                continue
            at, e = par
            primera = primera or at
            if at >= desde:
                lineas += sueltas  # una ilegible cuenta si lo que la sigue es reciente
                if e["autonomous"] and e["decision"] == "deny":
                    base = hashlib.sha256(linea.strip()).hexdigest()[:24]
                    repetidas[base] = repetidas.get(base, 0) + 1  # dos líneas idénticas son dos bloqueos
                    e["huella"] = "%s#%d" % (base, repetidas[base])
                    bloqueos.append(par)
            sueltas = 0
        lineas += sueltas  # cola rota de un fichero tocado hace poco
        recortado = recortado or bool(leido[1] and primera and primera >= desde)
    bloqueos.sort(key=lambda x: x[0])
    return bloqueos, lineas, ficheros, recortado


def _memoria(root):
    """Avisos anotados. Ilegible: ninguno, así que se repite en vez de callar."""
    estado, data = store.read_json(root + "/" + MEMORIA, "efectos")
    return data["avisos"] if estado == store.OK else []


def _sin_entregados(root, bloqueos, avisos):
    """Quita los bloqueos que iban en un aviso que Soul acusó."""
    estado, acuses, _ = store.read_jsonl(root + "/" + backup.ACUSES, "acuse")
    acusados = {a["id"] for a in acuses} if estado == store.OK else set()
    vistos = {h for a in avisos if a["id"] in acusados for h in a["huellas"]}
    return [(at, e) for at, e in bloqueos if e["huella"] not in vistos]


def _frases(bloqueos):
    merges, webs, otras = 0, [], {}
    for _at, e in bloqueos:
        if e["class"] == "merge":
            merges += 1
        elif e["class"] == "webfetch":
            host = e.get("host")
            host = host if isinstance(host, str) and _SITIO.fullmatch(host) else "sitio ilegible"
            webs.append((host, e.get("kind")))
        else:
            nombres = _CLASES.get(e["class"], _OTRA)
            otras[nombres] = otras.get(nombres, 0) + 1
    out = []
    if merges == 1:
        out.append("se bloqueó un merge por MCP; los merges van con grant")
    elif merges:
        out.append("se bloquearon %d merges por MCP; los merges van con grant" % merges)
    for (uno, varios), n in otras.items():
        out.append("se bloqueó 1 %s" % uno if n == 1 else "se bloquearon %d %s" % (n, varios))
    # Las webs al final: son lo único largo y el recorte a 300 no debe llevarse otra frase.
    if len(webs) == 1:
        host, kind = webs[0]
        kind = kind if isinstance(kind, str) else ""
        out.append(_SITIO_SOLO.get(kind, "se bloqueó una dirección que no se puede comprobar: %s") % host)
    elif webs:
        sitios = list(dict.fromkeys(h for h, _ in webs))
        lista = ", ".join(sitios[:MAX_SITIOS])
        if len(sitios) > MAX_SITIOS:
            lista += " y %d más" % (len(sitios) - MAX_SITIOS)
        out.append("se bloquearon %d webs (%s)" % (len(webs), lista))
    return out


def _peticion(ahora, bloqueos, lineas, ficheros, recortado):
    """`bloqueos`: los que aún no se entregaron."""
    frases = _frases(bloqueos)
    rotas = []
    if lineas:
        rotas.append("%d línea%s" % (lineas, "" if lineas == 1 else "s"))
    if ficheros:
        rotas.append("%d fichero%s" % (ficheros, "" if ficheros == 1 else "s"))
    if not frases:
        que = "No he podido leer el registro de bloqueos del guard: no sé si se bloqueó algo sin nadie delante."
    else:
        que = "Sin nadie delante%s: %s" % (" (al menos)" if recortado else "", "; ".join(frases))
        if rotas:
            que = "No he podido leer %s del registro. %s" % (" y ".join(rotas), que)
        que += "."
    if bloqueos:
        ultimo = bloqueos[-1][0]
        contenido = "\n".join(sorted(e["huella"] for _, e in bloqueos) + ["%d %d" % (lineas, ficheros)])
        pid = "%s%s-%s" % (PREFIJO, ultimo.strftime(_ID_TS), hashlib.sha256(contenido.encode()).hexdigest()[:12])
        caduca = ultimo + VENTANA
    else:
        pid = PREFIJO + "ilegible-" + ahora.strftime("%Y%m%d")
        caduca = ahora + VENTANA
    if frases:
        porque = "Pasó en las últimas 24 horas sin nadie que pudiera contestar."
        sin_respuesta = "Lo bloqueado no se ejecutó y sigue sin ejecutarse."
    else:
        porque = "El registro de decisiones del guard no se ha podido leer entero en las últimas 24 horas."
        sin_respuesta = "Seguirá sin saberse si se bloqueó algo."
    return {"id": pid, "fuente": "PENDIENTE_MANANA", "nivel": "N4", "critica": False, "desde": store.fmt(ahora),
            "que": que[:300],
            "por_que_ahora": "%s Detalle: %s." % (porque, REGISTRO),
            "si_no_contestas": sin_respuesta,
            "si_aplazas": "No pasa nada: el aviso sigue en la cola hasta que caduque.",
            "caduca": store.fmt(caduca)}


def publicar(root, env=None, ahora=None, base=None):
    """Publica (o sustituye) el aviso de bloqueos. Devuelve la petición escrita, o None si no hay cambios.

    peticiones.json ilegible: PulseError y no se sobrescribe.
    """
    ahora = ahora or store.now()
    fallos = []
    todos, lineas, ficheros, recortado = leer_bloqueos(rutas(env, base, fallos), ahora)
    ficheros += len(fallos)
    if not todos and not lineas and not ficheros:
        return None
    with store.lock(root):
        avisos = _memoria(root)
        bloqueos = _sin_entregados(root, todos, avisos)
        if not bloqueos and not lineas and not ficheros:
            return None
        pet = _peticion(ahora, bloqueos, lineas, ficheros, recortado)
        actuales = events._peticiones_vigentes(root)
        if any(p["id"] == pet["id"] for p in actuales):
            return None
        if bloqueos:  # antes que la petición: un aviso publicado siempre tiene su memoria
            corte = (ahora - VENTANA).strftime(_ID_TS)
            vivos = [a for a in avisos if a["id"][len(PREFIJO):][:len(corte)] >= corte and a["id"] != pet["id"]]
            vivos.append({"id": pet["id"], "huellas": [e["huella"] for _, e in bloqueos]})
            store.write_json_atomic(root, MEMORIA, {"schema_version": SCHEMA_VERSION, "avisos": vivos}, "efectos")
        events._write_peticiones(root, [p for p in actuales if not p["id"].startswith(PREFIJO)], pet)
    return pet
