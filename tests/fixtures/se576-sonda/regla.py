"""Regla de referencia de la sonda SE-576. No es el adaptador y no está registrada.

Uso: regla.py pre|post <pendientes.json> <directorio_de_estado>, con el payload por stdin.
pre: salida 2 si la pregunta no debe mostrarse. post: imprime los textos a registrar.
La regla no autentica quién escribe en su stdin: ver el informe en docs/research/.
"""
import hashlib
import json
import os
import string
import sys

OPCIONES = [{"label": "Guardar", "description": "Queda en tu memoria"},
            {"label": "No guardar", "description": "Borro la frase y no te la vuelvo a proponer igual"},
            {"label": "Ahora no", "description": "No guardo nada; te lo pregunto otro día"}]
PREFIJO, CORTE = "¿Guardo esto? «", "». Sale de "
# Lista de lo permitido, no de lo prohibido: hay invisibles en casi todas las categorías
# Unicode. Lo que no está aquí (también un acento descompuesto) no se pregunta.
PERMITIDOS = frozenset(string.ascii_letters + string.digits + string.punctuation + " "
                       "áéíóúüñçàèìòùâêîôûäëïöÁÉÍÓÚÜÑÇÀÈÌÒÙÂÊÎÔÛÄËÏÖ¿¡«»“”‘’–—…·ºª°€")


def canonica(texto, origen):
    return {"question": f"{PREFIJO}{texto}{CORTE}{origen}.", "header": "Memoria", "options": OPCIONES,
            "multiSelect": False}


def huella(valor):
    return hashlib.sha256(json.dumps(valor, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


def marca(estado, p):
    return os.path.join(estado, huella([p["session_id"], p["tool_use_id"]]))


def pre(p, pendientes, estado):
    with open(pendientes, encoding="utf-8") as f:
        lista = json.load(f)
    textos = [x["texto"] for x in lista]
    entrada = p["tool_input"]
    if set(entrada) != {"questions"}:
        return "la llamada trae campos que solo pone la persona"
    if any(c not in PERMITIDOS for t in textos for c in t):
        return "un pendiente tiene un carácter invisible o no permitido"
    # Sin «» el origen no puede imitar el corte, así que el texto se recupera por el último corte.
    if any(c not in PERMITIDOS or c in "«»" for x in lista for c in x["origen"]):
        return "un pendiente tiene un origen no permitido"
    validas = [canonica(x["texto"], x["origen"]) for x in lista]
    preguntas = entrada["questions"]
    if not preguntas or any(q not in validas for q in preguntas):
        return "la pregunta no coincide con ningún pendiente"
    if len({q["question"] for q in preguntas}) != len(preguntas):
        return "pregunta repetida"
    with open(marca(estado, p), "x") as f:
        f.write(huella(preguntas))
    return None


def post(p, estado):
    ruta = marca(estado, p)
    try:
        os.rename(ruta, ruta + ".usada")
    except FileNotFoundError:
        return []
    with open(ruta + ".usada") as f:
        armada = f.read()
    r = p["tool_response"]
    if "afkTimeoutMs" in r or r.get("annotations") or huella(r["questions"]) != armada:
        return []
    # El texto sale de lo mostrado, ya comprobado contra la huella; no se releen los pendientes.
    mostradas = {q["question"]: q["question"][len(PREFIJO):].rpartition(CORTE)[0] for q in r["questions"]}
    if not set(r["answers"]) <= set(mostradas):
        return []
    return [mostradas[q] for q, a in r["answers"].items() if a == "Guardar"]


def main(modo, pendientes, estado):
    p = json.load(sys.stdin)
    if p["tool_name"] != "AskUserQuestion":
        return 0
    if modo == "pre":
        motivo = pre(p, pendientes, estado)
        if motivo:
            print(motivo, file=sys.stderr)
            return 2
    else:
        for texto in post(p, estado):
            print(texto)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:4]))
    except Exception as error:  # fallo cerrado: en pre bloquea, en post no registra
        print(f"error: {type(error).__name__}", file=sys.stderr)
        sys.exit(2 if sys.argv[1:2] == ["pre"] else 1)
