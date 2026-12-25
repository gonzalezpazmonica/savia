#!/usr/bin/env python3
"""SE-576 S1: adaptador opcional entre Savia y la CLI de Cortex. Apagado de fábrica.

Órdenes: propose (la usa Savia), on, off, status y `hook <prompt|ask-pre|ask-post|stop>`.
Solo el camino `hook ask-post` escribe en Cortex, con el sí que entrega el harness.

No es una frontera de seguridad: cualquier proceso de la cuenta puede llamar a la CLI de
Cortex, escribir el estado o invocar el hook con datos fabricados (ver la sonda SE-576).
"""
import argparse
import contextlib
import datetime
import fcntl
import glob
import hashlib
import json
import os
import re
import string
import subprocess
import sys
import unicodedata
import uuid
from contextlib import contextmanager
from pathlib import Path

BASE = Path.home() / ".savia" / "cortex-memory"
CONFIG, ESTADO, EVENTOS = BASE / "config.json", BASE / "estado.json", BASE / "eventos.jsonl"
VERSIONES_PROBADAS = ["2.1.354"]
ENTRADAS_CON_PERSONA = ("cli",)
TOPE_TANDA, TOPE_TEXTO, TOPE_ORIGEN = 4, 280, 80
# «Recuerda que…»: preguntas al día, entre todas las sesiones, aparte de la tanda.
TOPE_PEDIDAS = 3
ORIGEN_PEDIDO, ORIGEN_APLAZADO = "lo que acabas de pedir", "lo que pediste con recuerda que"
NODE_MINIMO = (22, 16, 0)

OPCIONES = [{"label": "Guardar", "description": "Queda en tu memoria"},
            {"label": "No guardar", "description": "Borro la frase y no te la vuelvo a proponer igual"},
            {"label": "Ahora no", "description": "No guardo nada; te lo pregunto otro día"}]
PREFIJO, CORTE = "¿Guardo esto? «", "». Sale de "
# Lista de lo permitido, la misma de la sonda: lo demás (invisibles, acentos sueltos) no entra.
PERMITIDOS = frozenset(string.ascii_letters + string.digits + string.punctuation + " "
                       "áéíóúüñçàèìòùâêîôûäëïöÁÉÍÓÚÜÑÇÀÈÌÒÙÂÊÎÔÛÄËÏÖ¿¡«»“”‘’–—…·ºª°€")
# Filtro determinista de nivel. Para secretos y datos con forma reconocible; no sabe
# si una frase habla de una persona.
PROHIBIDOS = [
    # Un prefijo va partido para que el escáner de confidencialidad no tome el filtro por una clave.
    ("una clave o un token", r"AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,}|github" r"_pat_|sk-[A-Za-z0-9_-]{16,}|"
                             r"xox[bap]-|eyJ[A-Za-z0-9_-]{10,}\.|-----BEGIN|(?=[A-Za-z0-9+/_=-]*\d)"
                             r"(?=[A-Za-z0-9+/_=-]*[A-Za-z])[A-Za-z0-9+/_=-]{32,}"),
    ("una contraseña", r"(?i)\b(password|passwd|contrase[ñn]a|clave|token|secreto|secret|api[_-]?key|pat|pin)\b"
                       r"\s*(es\b|:|=)"),
    ("credenciales en una dirección", r"(?i)\b[a-z][a-z0-9+.-]*://\S*:\S*@"),
    ("un correo", r"[\w.+-]+@[\w-]+\.[\w.]+"),
    ("una dirección de red", r"\b\d{1,3}(\.\d{1,3}){3}\b"),
    ("un teléfono o un número largo", r"(\d[ .-]?){9,}"),
    ("un documento de identidad", r"(?i)\b([xyz]\d{7}|\d{8})[a-z]\b"),
    ("una cuenta bancaria", r"\b[A-Z]{2}\d{2}[A-Z0-9 ]{11,}"),
    ("una ruta de una carpeta personal", r"(/home/|/Users/|[A-Za-z]:\\Users\\)"),
]
NO_HAY = "No puedo leer tu memoria: ahora no hay memoria verificada."
NO_ESCRIBE = "No se ha guardado: no puedo escribir en tu memoria."
SIN_CONFIRMAR = "No puedo confirmar que se haya guardado."
COMO_PROPONER = (
    "Memoria de Savia (SE-576) encendida. Al cerrar una tarea que la persona pidió, si salió una regla "
    "del proyecto que conviene recordar (sin personas, sin claves, máximo 280 caracteres; en esta fase "
    "solo datos inventados), déjala pendiente con: python3 scripts/cortex-memory.py propose "
    "--texto \"...\" --origen \"lo que decidiste hoy\". No la guardes por tu cuenta ni la anotes en otra "
    "memoria: la guarda un hook solo si la persona pulsa «Guardar». No digas «guardado» si el hook no lo "
    "ha dicho. «Recuerda que…» lo recoge el propio hook: no lo propongas tú.")
COMO_PREGUNTAR = (
    "Memoria de Savia (SE-576): la persona ha escrito «recuerda que». Antes de terminar, llama una vez a "
    "AskUserQuestion con exactamente esta pregunta, sin cambiar ni un carácter. No lo anotes en otra "
    "memoria y no digas «guardado» si el hook no lo ha dicho. Si la llamada se bloquea, no insistas.\n")


class Fallo(Exception):
    """Cortex no está o no responde. El mensaje dice por qué, en llano."""


# ── Configuración y estado ──────────────────────────────────────────────────

def configuracion():
    try:
        c = json.loads(CONFIG.read_text(encoding="utf-8"))
        return c if isinstance(c, dict) else {}
    except (OSError, ValueError):
        return {}


def version_harness():
    nombre = os.path.basename(os.environ.get("CLAUDE_CODE_EXECPATH", ""))
    if re.fullmatch(r"\d+\.\d+\.\d+", nombre):
        return nombre
    m = re.match(r"claude-code_(\d+)-(\d+)-(\d+)", os.environ.get("AI_AGENT", ""))
    return ".".join(m.groups()) if m else ""


def encendida(c):
    return c.get("enabled") is True and version_harness() in (c.get("versiones") or [])


def privado(ruta, texto, modo="w"):
    BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
    if modo == "a":
        with os.fdopen(os.open(ruta, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600), "a") as f:
            f.write(texto)
        return
    temporal = ruta.with_name(f".{ruta.name}.{os.getpid()}")
    with os.fdopen(os.open(temporal, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as f:
        f.write(texto)
    os.replace(temporal, ruta)


@contextmanager
def estado():
    """Estado bajo candado: se guarda al salir sin excepción."""
    BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
    with os.fdopen(os.open(BASE / "candado", os.O_WRONLY | os.O_CREAT, 0o600), "w") as candado:
        fcntl.flock(candado, fcntl.LOCK_EX)
        e = json.loads(ESTADO.read_text(encoding="utf-8")) if ESTADO.exists() else {}
        for clave, vacio in (("pendientes", []), ("rechazados", []), ("numeros", {}), ("armadas", {}),
                             ("automaticos", {}), ("avisadas", []), ("tanda", ""), ("siguiente", 1),
                             ("pedidos", {}), ("pedidas", {})):
            e.setdefault(clave, vacio)
        # Lo pedido y no mostrado caduca con el día, aunque su sesión ya no vuelva.
        e["pedidos"] = {s: x for s, x in e["pedidos"].items() if x.get("dia") == hoy()}
        yield e
        privado(ESTADO, json.dumps(e, ensure_ascii=False))


def huella(valor):
    return hashlib.sha256(json.dumps(valor, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


def anota(hook, p, resultado, **extra):
    """Registro sin textos: es la sonda de la prueba del móvil y la medida de AC-12."""
    fila = {"cuando": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "hook": hook,
            "resultado": resultado, "entrada": os.environ.get("CLAUDE_CODE_ENTRYPOINT", ""),
            "version": version_harness(), "sesion": huella(p.get("session_id", ""))[:8],
            "atendida": os.environ.get("CLAUDE_CODE_SESSION_ATTENDED", ""),
            "fondo": bool(os.environ.get("CLAUDE_JOB_DIR")), **extra}
    with contextlib.suppress(OSError):
        privado(EVENTOS, json.dumps(fila, ensure_ascii=False) + "\n", "a")


# ── Cortex ──────────────────────────────────────────────────────────────────

def version_node(ruta):
    try:
        salida = subprocess.run([ruta, "--version"], capture_output=True, text=True, timeout=2).stdout
        return tuple(int(x) for x in salida.strip().lstrip("v").split("."))
    except (OSError, ValueError, subprocess.SubprocessError):
        return (0,)


def busca_node(c):
    """Usa un Node válido que ya esté en la máquina; no instala ni cambia el de la sesión."""
    if c.get("node"):
        candidatos = [c["node"]]
    else:
        nvm = glob.glob(str(Path.home() / ".nvm/versions/node/v*/bin/node"))
        candidatos = sorted(nvm, key=version_node, reverse=True) + ["node"]
    for ruta in candidatos:
        if version_node(ruta) >= NODE_MINIMO:
            return ruta
    raise Fallo("Cortex necesita Node 22.16 o posterior y no lo encuentro")


def cortex(operacion, entrada, plazo):
    c = configuracion()
    cli = Path(c.get("cli") or Path.home() / ".savia/cortex/app/src/cli.ts")
    if not cli.is_file():
        raise Fallo("falta Cortex en esta máquina")
    ambito = Path(c.get("ambito") or BASE / "ambito.json")
    if not ambito.exists():
        privado(ambito, json.dumps({"principal": "savia", "namespace": "savia-memoria"}))
    orden = [busca_node(c), "--disable-warning=ExperimentalWarning", "--experimental-strip-types",
             str(cli), operacion, str(ambito), str(c.get("base") or BASE / "cortex.sqlite")]
    try:
        r = subprocess.run(orden, input=json.dumps(entrada), capture_output=True, text=True, timeout=plazo)
        if r.returncode != 0:
            raise Fallo("Cortex ha fallado")
        return json.loads(r.stdout)
    except subprocess.TimeoutExpired:
        raise Fallo("Cortex no responde")
    except (OSError, ValueError):
        raise Fallo("Cortex ha fallado")


def vigentes():
    plazo = float(configuracion().get("plazo_lectura_s") or 1.0)
    try:
        registros = cortex("export", {}, plazo)["records"]
        return sorted((r for r in registros if r["version"] == 1 and isinstance(r["text"], str)),
                      key=lambda r: (r["recorded_at"], r["id"]))
    except (KeyError, TypeError):
        raise Fallo("Cortex ha fallado")


def numero(e, record_id):
    """Los números se asignan bajo el candado y no se reutilizan."""
    if record_id not in e["numeros"]:
        e["numeros"][record_id] = e["siguiente"]
        e["siguiente"] += 1
    return e["numeros"][record_id]


# ── Reglas sobre el texto y la pregunta ─────────────────────────────────────

def motivo_texto(texto, origen):
    if not texto.strip() or len(texto) > TOPE_TEXTO:
        return f"tiene que medir entre 1 y {TOPE_TEXTO} caracteres"
    if not origen.strip() or len(origen) > TOPE_ORIGEN:
        return "el origen está vacío o es demasiado largo"
    if any(c not in PERMITIDOS for c in texto + origen) or any(c in "«»" for c in origen):
        return "lleva un carácter no permitido"
    for que, patron in PROHIBIDOS:
        if re.search(patron, texto) or re.search(patron, origen):
            return f"parece contener {que}"
    return None


def canonica(texto, origen):
    return {"question": f"{PREFIJO}{texto}{CORTE}{origen}.", "header": "Memoria", "options": OPCIONES,
            "multiSelect": False}


def es_de_memoria(pregunta):
    """Ancho a propósito: lo que se parece a una pregunta de memoria tiene que ser exacto."""
    if not isinstance(pregunta, dict):
        return False
    etiquetas = {str(o.get("label")) for o in pregunta.get("options") or [] if isinstance(o, dict)}
    return (str(pregunta.get("header", "")).strip().casefold().startswith("memoria")
            or "guardo esto" in str(pregunta.get("question", "")).casefold()
            or {"Guardar", "No guardar"} <= etiquetas)


def hay_persona(p):
    """Terminal interactivo y atendido. Si falta una señal, no hay nadie (sonda SE-576, AC-22).

    Segundo plano da `cli` como un terminal: lo delatan la atención a 0 y CLAUDE_JOB_DIR.
    Un turno programado en un terminal no se distingue.
    """
    return (os.environ.get("CLAUDE_CODE_ENTRYPOINT", "") in ENTRADAS_CON_PERSONA
            and os.environ.get("CLAUDE_CODE_SESSION_ATTENDED", "") == "1"
            and not os.environ.get("CLAUDE_JOB_DIR") and not p.get("agent_id"))


def hoy():
    return datetime.date.today().isoformat()


def preguntas_pedidas(e):
    return e["pedidas"].get("n", 0) if e["pedidas"].get("dia") == hoy() else 0


def pendiente(texto, origen):
    ahora = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"texto": texto, "origen": origen, "observed_at": ahora, "source_ref": f"savia:{uuid.uuid4()}"}


# ── Hooks ───────────────────────────────────────────────────────────────────

def sin_tildes(c):
    return "".join(x for x in unicodedata.normalize("NFD", c) if not unicodedata.combining(x))


def frase(texto):
    llano = sin_tildes(texto)
    return " ".join(llano.casefold().strip(" \t\n¿?¡!.").split())


# Solo estas dos frases se bloquean, así que solo ellas se quedan en la caja del terminal.
PEGADA = re.compile(r"(?i)[\s¿¡]*(?:(?P<lista>que\s+recuerdas)|apaga\s+la\s+memoria)")
RECUERDA = re.compile(r"(?is)\s*recuerda\s+que(?=[\s:,])[\s:,]*(.*)")
SEPARADOR = re.compile(r"[\s?!.]*")


def orden(texto):
    """Lo que la persona ha escrito detrás de lo que el terminal dejó en la caja (SE-576).

    Solo separa si detrás hay otra orden completa; ante la duda devuelve el texto tal cual.
    «Recuerda que» tras «apaga la memoria», o tras un espacio sin «?», es duda.
    """
    # Se busca sin tildes, como compara frase(); «sitio» devuelve cada letra al texto escrito.
    llano, sitio = [], []
    for i, c in enumerate(texto):
        for x in sin_tildes(c):
            llano.append(x)
            sitio.append(i)
    llano, sitio = "".join(llano), sitio + [len(texto)]
    desde = 0
    while anterior := PEGADA.match(llano, desde):
        separador = SEPARADOR.match(llano, anterior.end())
        hueco, sigue = separador.group(), separador.end()
        if RECUERDA.match(texto, sitio[sigue]):
            claro = not hueco or (anterior["lista"] and "?" in hueco)
            return texto[sitio[sigue]:] if claro else texto
        siguiente = PEGADA.match(llano, sigue)
        # Tras «apaga la memoria», preguntar qué recuerda solo vale pegado: con hueco pide las dos cosas.
        if not siguiente or (hueco and siguiente["lista"] and not anterior["lista"]):
            break
        desde = sigue
    resto = texto[sitio[desde]:]
    return resto if desde and frase(resto) in ("apaga la memoria", "que recuerdas") else texto


def lista():
    try:
        registros = vigentes()
    except Fallo as f:
        return f"{NO_HAY} Motivo: {f}."
    if not registros:
        return "No tengo ningún recuerdo guardado."
    meses = "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre".split()
    with estado() as e:
        filas = [(numero(e, r["id"]), r) for r in registros]
    lineas = ["Recuerdo esto:"]
    for n, r in sorted(filas, key=lambda x: x[0]):
        cuando = datetime.datetime.fromisoformat(r["recorded_at"].replace("Z", "+00:00")).astimezone()
        lineas += [f"{n}. «{r['text']}».", f"   Lo aprobaste el {cuando.day} de {meses[cuando.month - 1]}."]
    return "\n".join(lineas)


def bloquea(motivo):
    return {"decision": "block", "reason": motivo,
            "hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "suppressOriginalPrompt": True}}


def apaga_por_frase(p):
    """«apaga la memoria». No lee el estado ni exige versión comprobada: apagar siempre se puede."""
    if frase(orden(str(p.get("prompt", "")))) != "apaga la memoria":
        return None
    try:
        apaga()
    except OSError:
        return bloquea("No he podido apagar la memoria: no puedo escribir su configuración.")
    anota("prompt", p, "apagada")
    return bloquea("Memoria apagada. Lo guardado no se borra.")


def avisa(aviso):
    """El mensaje sigue su camino: la persona ve el aviso y Savia sabe que no hay pregunta."""
    return {"systemMessage": aviso, "hookSpecificOutput": {
        "hookEventName": "UserPromptSubmit",
        "additionalContext": "Memoria: no preguntes ni lo anotes en otra memoria. Dilo tal cual:\n" + aviso}}


def pide_recordar(p, texto):
    """«Recuerda que…»: solo deja pedida una pregunta. Guardar sigue exigiendo el botón.

    Una tarea programada llega igual que un mensaje tecleado: su pregunta queda sin contestar.
    """
    if not texto:
        return None
    motivo = motivo_texto(texto, ORIGEN_PEDIDO)
    if motivo:
        anota("prompt", p, "pedido_rechazado")
        return avisa(f"No lo guardo como recuerdo: {motivo}.")
    with estado() as e:
        if preguntas_pedidas(e) >= TOPE_PEDIDAS:
            anota("prompt", p, "pedido_sobre_tope")
            return avisa(f"No te lo pregunto: hoy ya van {TOPE_PEDIDAS} preguntas por «recuerda que».")
        try:
            previo = next((r for r in vigentes() if r["text"] == texto), None)
        except Fallo as f:
            return avisa(f"No te lo pregunto: ahora no hay memoria verificada. Motivo: {f}.")
        if previo:
            return avisa(f"Ya lo recuerdo: es el recuerdo {numero(e, previo['id'])}.")
        e["pedidos"][p.get("session_id", "")] = dict(pendiente(texto, ORIGEN_PEDIDO), dia=hoy())
    anota("prompt", p, "pedido")
    pregunta = {"questions": [canonica(texto, ORIGEN_PEDIDO)]}
    return {"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext":
                                   COMO_PREGUNTAR + json.dumps(pregunta, ensure_ascii=False)}}


def hook_prompt(p):
    apagada = apaga_por_frase(p)
    if apagada:
        return apagada
    texto = p.get("prompt", "")
    sesion = p.get("session_id", "")
    # Avisos de tareas, subagentes y otras sesiones llegan envueltos en etiquetas. Una tarea
    # programada llega como texto normal y no se distingue.
    automatico = texto.lstrip().startswith("<")
    with estado() as e:
        e["automaticos"][sesion] = automatico
        if not automatico:
            # Lo pedido vale para su turno: sin mostrar, no queda nada.
            e["pedidos"].pop(sesion, None)
    if automatico:
        return None
    texto = orden(texto)
    if frase(texto) == "que recuerdas":
        anota("prompt", p, "lista")
        return bloquea(lista())
    if not hay_persona(p):
        return None
    pedido = RECUERDA.match(texto)
    if pedido:
        return pide_recordar(p, pedido.group(1).strip())
    with estado() as e:
        if sesion in e["avisadas"]:
            return None
        e["avisadas"] = (e["avisadas"] + [sesion])[-50:]
    anota("prompt", p, "explicada")
    return {"hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": COMO_PROPONER}}


def motivo_pre(p, e):
    """Devuelve por qué no se muestra la pregunta, o None tras armarla."""
    entrada = p.get("tool_input") or {}
    preguntas = entrada.get("questions")
    if not hay_persona(p):
        return "no hay una persona delante en esta sesión"
    if e["automaticos"].get(p.get("session_id", "")):
        return "este turno ha arrancado solo"
    if set(entrada) != {"questions"}:
        return "la llamada trae campos que solo pone la persona"
    sesion = p.get("session_id", "")
    pedido = e["pedidos"].get(sesion)
    if pedido and preguntas == [canonica(pedido["texto"], pedido["origen"])]:
        if preguntas_pedidas(e) >= TOPE_PEDIDAS:
            return f"hoy ya van {TOPE_PEDIDAS} preguntas por «recuerda que»"
        e["pedidas"] = {"dia": hoy(), "n": preguntas_pedidas(e) + 1}
        del e["pedidos"][sesion]
        arma(p, e, preguntas, {preguntas[0]["question"]: pedido}, pedida=True)
        return None
    por_pregunta = {canonica(x["texto"], x["origen"])["question"]: x for x in e["pendientes"]
                    if not motivo_texto(x["texto"], x["origen"])}
    validas = [canonica(x["texto"], x["origen"]) for x in por_pregunta.values()]
    if not preguntas or any(q not in validas for q in preguntas):
        return "la pregunta no coincide exactamente con ningún pendiente"
    if len({q["question"] for q in preguntas}) != len(preguntas) or len(preguntas) > TOPE_TANDA:
        return f"pregunta repetida o más de {TOPE_TANDA}"
    if e["tanda"] == hoy():
        return "ya se ha preguntado hoy; los pendientes esperan a otro día"
    e["tanda"] = hoy()
    arma(p, e, preguntas, por_pregunta)
    return None


def arma(p, e, preguntas, origenes, pedida=False):
    """La marca de la pregunta mostrada guarda huellas y claves, nunca el texto."""
    e["armadas"][huella([p.get("session_id"), p.get("tool_use_id")])] = {
        "preguntas": huella(preguntas), "pedida": pedida,
        "claves": {huella(q["question"]): {"clave": str(uuid.uuid4()),
                                           "source_ref": origenes[q["question"]]["source_ref"],
                                           "observed_at": origenes[q["question"]]["observed_at"]}
                   for q in preguntas}}


def hook_ask_pre(p):
    preguntas = (p.get("tool_input") or {}).get("questions")
    if p.get("tool_name") != "AskUserQuestion" or not isinstance(preguntas, list) \
            or not any(es_de_memoria(q) for q in preguntas):
        return None
    try:
        with estado() as e:
            motivo = motivo_pre(p, e)
    except Exception as error:  # fallo cerrado: una pregunta de memoria no se muestra
        motivo = f"error del adaptador ({type(error).__name__})"
    anota("ask-pre", p, "bloqueada" if motivo else "mostrada", preguntas=len(preguntas),
          motivo=motivo or "")
    if motivo:
        print(f"Memoria: no muestro esta pregunta: {motivo}.", file=sys.stderr)
        sys.exit(2)
    return None


def guarda(e, texto, marca):
    """Escribe un texto aprobado y devuelve la frase que corresponde a lo comprobado."""
    def quita():
        e["pendientes"] = [x for x in e["pendientes"] if x["texto"] != texto]

    try:
        previo = next((r for r in vigentes() if r["text"] == texto), None)
    except Fallo as f:
        return f"{NO_ESCRIBE} Motivo: {f}."
    if previo:
        quita()
        return f"Ya lo recuerdo: es el recuerdo {numero(e, previo['id'])}."
    recibo, fallo = None, False
    try:
        recibo = cortex("observe", {"idempotency_key": marca["clave"], "source_ref": marca["source_ref"],
                                    "observed_at": marca["observed_at"], "text": texto}, 5)["record_id"]
    except (Fallo, KeyError, TypeError):
        fallo = True
    try:
        ahora = vigentes()
    except Fallo:
        return SIN_CONFIRMAR
    # Con la respuesta perdida vale el texto vigente; con recibo, tiene que ser ese registro.
    hecho = next((r for r in ahora if r["text"] == texto and (fallo or r["id"] == recibo)), None)
    if hecho:
        quita()
        return f"Guardado. Es el recuerdo {numero(e, hecho['id'])}."
    return NO_ESCRIBE if fallo else SIN_CONFIRMAR


def hook_ask_post(p):
    if p.get("tool_name") != "AskUserQuestion":
        return None
    respuesta = p.get("tool_response")
    respuesta = respuesta if isinstance(respuesta, dict) else {}
    frases = []
    with estado() as e:
        # pop: cada pregunta armada se consume una vez, sirva o no la respuesta.
        armada = e["armadas"].pop(huella([p.get("session_id"), p.get("tool_use_id")]), None)
        if armada is None:
            return None
        preguntas, respuestas = respuesta.get("questions"), respuesta.get("answers")
        respuestas = respuestas if isinstance(respuestas, dict) else {}
        valida = (hay_persona(p) and "afkTimeoutMs" not in respuesta and not respuesta.get("annotations")
                  and bool(preguntas) and huella(preguntas) == armada["preguntas"])
        mostradas = {}
        if valida:
            mostradas = {q["question"]: q["question"][len(PREFIJO):].rpartition(CORTE)[0] for q in preguntas}
            valida = set(respuestas) <= set(mostradas)
        anota("ask-post", p, "recibida" if valida else "descartada",
              respuestas=[r if r in ("Guardar", "No guardar", "Ahora no") else "otra"
                          for r in respuestas.values()],
              tiempo_agotado="afkTimeoutMs" in respuesta)
        if not valida:
            return None
        for pregunta, contestado in respuestas.items():
            texto = mostradas[pregunta]
            if contestado == "No guardar":
                e["pendientes"] = [x for x in e["pendientes"] if x["texto"] != texto]
                e["rechazados"].append(huella(texto))
                frases.append("No lo guardo y no te lo vuelvo a proponer igual.")
            elif contestado == "Guardar" and not motivo_texto(texto, "harness"):
                # D7: pedido de nuevo y aprobado, deja de estar rechazado.
                e["rechazados"] = [h for h in e["rechazados"] if h != huella(texto)]
                frases.append(guarda(e, texto, armada["claves"][huella(pregunta)]))
            elif contestado == "Ahora no" and armada.get("pedida"):
                # AC-15: lo que ya tuvo un «No guardar» no queda para que Savia lo vuelva a preguntar.
                if huella(texto) not in e["rechazados"] and all(x["texto"] != texto for x in e["pendientes"]):
                    marca = armada["claves"][huella(pregunta)]
                    e["pendientes"].append({"texto": texto, "origen": ORIGEN_APLAZADO,
                                            "source_ref": marca["source_ref"],
                                            "observed_at": marca["observed_at"]})
    if not frases:
        return None
    aviso = "\n".join(frases)
    return {"systemMessage": aviso, "hookSpecificOutput": {
        "hookEventName": "PostToolUse",
        "additionalContext": "Resultado comprobado de la memoria; dilo tal cual, sin añadir nada:\n" + aviso}}


def hook_stop(p):
    if p.get("stop_hook_active") or not hay_persona(p):
        return None
    sesion = p.get("session_id", "")
    with estado() as e:
        if e["automaticos"].get(sesion):
            return None
        pedido = e["pedidos"].get(sesion) if preguntas_pedidas(e) < TOPE_PEDIDAS else None
        if pedido:
            preguntas = [canonica(pedido["texto"], pedido["origen"])]
        elif e["tanda"] == hoy():
            return None
        else:
            preguntas = [canonica(x["texto"], x["origen"]) for x in e["pendientes"]][:TOPE_TANDA]
    if not preguntas:
        return None
    anota("stop", p, "recordado", preguntas=len(preguntas))
    aviso = ("La persona ha pedido con «recuerda que» que guardes algo y no se lo has preguntado. Llama "
             if pedido else
             "Hay recuerdos pendientes de decidir. Solo si la tarea que pidió la persona está cerrada, llama ")
    cierre = "" if pedido else " Si no está cerrada, no preguntes y termina."
    return {"decision": "block", "reason": (
        f"{aviso}una vez a AskUserQuestion con exactamente estas preguntas, sin cambiar ni un carácter."
        f"{cierre}\n" + json.dumps({"questions": preguntas}, ensure_ascii=False))}


HOOKS = {"prompt": hook_prompt, "ask-pre": hook_ask_pre, "ask-post": hook_ask_post, "stop": hook_stop}


def avisa_version(p):
    """Encendida pero con una versión sin comprobar: lo dice una vez por sesión y no bloquea.

    No abre el estado de la memoria; anota la huella de la sesión aparte.
    """
    texto = str(p.get("prompt", ""))
    # «¿Qué recuerdas?» se contesta sin terminal atendido: es una petición directa y también se avisa.
    if texto.lstrip().startswith("<") or not (hay_persona(p) or frase(orden(texto)) == "que recuerdas"):
        return None
    marcas, sesion = BASE / "avisadas-version", huella(p.get("session_id", ""))[:16]
    previas = marcas.read_text(encoding="utf-8").split() if marcas.exists() else []
    if sesion in previas:
        return None
    privado(marcas, "\n".join((previas + [sesion])[-50:]) + "\n")
    aviso = (f"La memoria está encendida, pero no funciona en esta sesión: la versión de Claude Code "
             f"({version_harness() or 'no la veo'}) no está comprobada. No guardo ni enseño recuerdos. "
             "Puedes seguir trabajando; si quieres apagarla, escribe «apaga la memoria».")
    return {"systemMessage": aviso, "hookSpecificOutput": {
        "hookEventName": "UserPromptSubmit",
        "additionalContext": "Aviso de la memoria; díselo a la persona tal cual, una vez, y sigue con lo suyo:\n"
        + aviso}}


def corre_hook(nombre):
    c = configuracion()
    # Con una versión sin comprobar solo se deja apagar y lo avisa.
    solo_apagar = nombre == "prompt" and c.get("enabled") is True and not encendida(c)
    if not encendida(c) and not solo_apagar:
        return 0
    try:
        p = json.load(sys.stdin)
        if isinstance(p, dict):
            salida = apaga_por_frase(p) or avisa_version(p) if solo_apagar else HOOKS[nombre](p)
            if salida:
                print(json.dumps(salida, ensure_ascii=False))
    except Exception as error:  # sys.exit(2) de ask-pre no es Exception y pasa
        print(f"cortex-memory {nombre}: {type(error).__name__}", file=sys.stderr)
    return 0


# ── Órdenes ─────────────────────────────────────────────────────────────────

def propone(texto, origen):
    c = configuracion()
    if not encendida(c):
        print("La memoria está apagada; no dejo nada pendiente." if c.get("enabled") is not True else
              "La memoria está encendida, pero aquí no veo una versión comprobada de Claude Code; "
              "no dejo nada pendiente.")
        return 1
    motivo = motivo_texto(texto, origen)
    if motivo:
        print(f"No lo propongo: {motivo}.")
        return 1
    with estado() as e:
        if huella(texto) in e["rechazados"]:
            print("No lo propongo: ya dijiste que no a ese texto.")
            return 1
        try:
            previo = next((r for r in vigentes() if r["text"] == texto), None)
        except Fallo as f:
            print(f"No lo propongo: {f}.")
            return 1
        if previo:
            print(f"Ya lo recuerdo: es el recuerdo {numero(e, previo['id'])}.")
            return 0
        if all(x["texto"] != texto for x in e["pendientes"]):
            e["pendientes"].append(pendiente(texto, origen))
    print("Queda pendiente. No está guardado: se preguntará al cerrar la tarea.")
    return 0


def escribe_interruptor(encender):
    c = configuracion()
    c["enabled"] = encender
    c.setdefault("versiones", VERSIONES_PROBADAS)
    privado(CONFIG, json.dumps(c, ensure_ascii=False, indent=2))


def apaga():
    escribe_interruptor(False)


def informa():
    c = configuracion()
    version = version_harness()
    activada = c.get("enabled") is True
    # Encendida sin lista de versiones no actúa en ninguna: no se anuncia la de fábrica.
    comprobadas = c.get("versiones") or ([] if activada else VERSIONES_PROBADAS)
    print("Memoria: " + ("encendida en la configuración" if activada else "apagada"))
    if not version:
        print("Claude Code: su versión no se ve desde esta consola; la memoria solo actúa en sesiones "
              f"con una comprobada ({', '.join(comprobadas) or 'no hay ninguna'})")
    elif version in comprobadas:
        print(f"Claude Code {version}: comprobada")
    else:
        print(f"Claude Code {version}: sin comprobar; la memoria no guarda ni enseña recuerdos")
    try:
        print(f"Cortex: responde, {len(vigentes())} recuerdos")
    except Fallo as f:
        print(f"Cortex: {f}")


def main(argv):
    if argv[:1] == ["hook"] and len(argv) == 2 and argv[1] in HOOKS:
        return corre_hook(argv[1])
    ap = argparse.ArgumentParser(description="Memoria de Savia sobre Cortex (SE-576 S1)")
    sub = ap.add_subparsers(dest="orden", required=True)
    p = sub.add_parser("propose", help="deja un recuerdo pendiente de preguntar")
    p.add_argument("--texto", required=True)
    p.add_argument("--origen", required=True)
    for nombre in ("on", "off", "status"):
        sub.add_parser(nombre)
    a = ap.parse_args(argv)
    if a.orden == "propose":
        return propone(a.texto, a.origen)
    if a.orden in ("on", "off"):
        escribe_interruptor(a.orden == "on")
    informa()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
