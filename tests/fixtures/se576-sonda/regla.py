"""Regla de referencia de la sonda SE-576. No es el adaptador y no está registrada.

Uso: regla.py pre|post <pendientes.json> <directorio_de_estado>, con el payload por stdin.
pre: salida 2 si la pregunta no debe mostrarse. post: imprime los textos a registrar.
La regla no autentica quién escribe en su stdin: ver el informe en docs/research/.
"""
import hashlib
import json
import os
import sys
import unicodedata

OPCIONES = [{"label": "Guardar", "description": "Queda como recuerdo"},
            {"label": "No guardar", "description": "Se descarta"},
            {"label": "Ahora no", "description": "Se vuelve a preguntar otro dia"}]


def canonica(texto):
    return {"question": f"¿Guardo esto? «{texto}»", "header": "Memoria", "options": OPCIONES,
            "multiSelect": False}


def huella(valor):
    return hashlib.sha256(json.dumps(valor, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


def marca(estado, p):
    return os.path.join(estado, huella([p["session_id"], p["tool_use_id"]]))


def pre(p, textos, estado):
    entrada = p["tool_input"]
    if set(entrada) != {"questions"}:
        return "la llamada trae campos que solo pone la persona"
    if any(unicodedata.category(c).startswith("C") for t in textos for c in t):
        return "un pendiente tiene un carácter invisible"
    validas = [canonica(t) for t in textos]
    preguntas = entrada["questions"]
    if not preguntas or any(q not in validas for q in preguntas):
        return "la pregunta no coincide con ningún pendiente"
    if len({q["question"] for q in preguntas}) != len(preguntas):
        return "pregunta repetida"
    with open(marca(estado, p), "x") as f:
        f.write(huella(preguntas))
    return None


def post(p, textos, estado):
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
    # El texto sale de lo que se mostró, ya comprobado contra la huella.
    mostradas = {canonica(t)["question"]: t for t in textos}
    visibles = {q["question"] for q in r["questions"]}
    if not set(r["answers"]) <= visibles:
        return []
    return [mostradas[q] for q, a in r["answers"].items() if a == "Guardar"]


def main(modo, pendientes, estado):
    p = json.load(sys.stdin)
    with open(pendientes) as f:
        textos = [x["texto"] for x in json.load(f)]
    if p["tool_name"] != "AskUserQuestion":
        return 0
    if modo == "pre":
        motivo = pre(p, textos, estado)
        if motivo:
            print(motivo, file=sys.stderr)
            return 2
    else:
        for texto in post(p, textos, estado):
            print(texto)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:4]))
    except Exception as error:  # fallo cerrado: en pre bloquea, en post no registra
        print(f"error: {type(error).__name__}", file=sys.stderr)
        sys.exit(2 if sys.argv[1:2] == ["pre"] else 1)
