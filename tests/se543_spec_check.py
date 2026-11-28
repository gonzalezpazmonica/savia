#!/usr/bin/env python3
"""SE-543: comprobador de coherencia de la spec de KEV, EPSS y vigía diaria.

Uso: python3 -I tests/se543_spec_check.py <spec.md> [<raiz-repo>]
Exit 0 si es coherente; 1 con un motivo por línea en stderr; 2 si no se puede leer.

Cubre los hallazgos de la revisión independiente r1:
- P1-1: el ejemplo 2 no atribuye a Sonora la versión de pillow de los workers de Vaults.
- P2-1: cada aviso de ejemplo de D7 dice qué hacer (versión corregida o «no hay versión
  corregida») y cada campo cabe en los 300 caracteres del esquema.
- P2-2: los caracteres que D5 admite en `nombre` caben en el patrón de `id` de
  peticiones.schema.json, y el id distingue la clave completa (aviso, paquete, versión).
- P2-3: la spec conserva las peticiones vigentes de `dependencias-` hasta su caducidad
  (no copia la reescritura de nocturna.py) y tiene un AC de tercera pasada que lo prueba.
Límite declarado: lo textual solo prueba que la regla está escrita, no que S2 la cumpla.
"""
import json
import os
import re
import sys

ERR = []


def err(msg):
    ERR.append(msg)


def char_class(pattern):
    """Caracteres literales y rangos de la primera clase [...] de un patrón simple."""
    m = re.search(r"\[([^\]]+)\]\{", pattern)
    if not m:
        return None
    body, chars, i = m.group(1), set(), 0
    while i < len(body):
        if i + 2 < len(body) and body[i + 1] == "-":
            chars.update(chr(c) for c in range(ord(body[i]), ord(body[i + 2]) + 1))
            i += 3
        else:
            chars.add(body[i])
            i += 1
    return chars


def main():
    if len(sys.argv) < 2:
        print("uso: se543_spec_check.py <spec.md> [raiz]", file=sys.stderr)
        return 2
    spec_path = sys.argv[1]
    root = sys.argv[2] if len(sys.argv) > 2 else os.getcwd()
    try:
        text = open(spec_path, encoding="utf-8").read()
        schema = json.load(open(os.path.join(root, "projects/pulse/schemas/peticiones.schema.json"),
                                encoding="utf-8"))
    except (OSError, UnicodeDecodeError, ValueError) as e:
        print("no se puede leer: %s" % e, file=sys.stderr)
        return 2

    # P1-1: 12.3.0 es de los workers de Vaults, no de Sonora.
    for n, line in enumerate(text.splitlines(), 1):
        if "12.3.0" in line and "Vaults" not in line:
            err("línea %d: pillow 12.3.0 sin atribuir a los workers de Vaults" % n)

    # P2-1: los ejemplos de D7 dicen qué hacer y caben en 300 caracteres por campo.
    bloques, actual = [], None
    for line in text.splitlines():
        if line.startswith("```"):
            if actual is None:
                actual = []
            else:
                bloques.append("\n".join(actual) + "\n")
                actual = None
        elif actual is not None:
            actual.append(line)
    bloques = [b for b in bloques if b.startswith("Pendiente de ti")]
    if len(bloques) < 2:
        err("faltan los dos ejemplos de D7 (%d)" % len(bloques))
    for k, b in enumerate(bloques, 1):
        lineas = b.rstrip("\n").splitlines()
        que = next((l[2:] for l in lineas if l.startswith("- ")), "")
        if "Arreglo:" not in que and "no hay versión corregida" not in que:
            err("ejemplo %d: no dice qué hacer (versión corregida o «no hay versión corregida»)" % k)
        campos = {"que": que}
        for l in lineas:
            s = l.strip()
            for etiqueta, clave in (("Por qué ahora:", "por_que_ahora"), ("Si no contestas:", "si_no_contestas"),
                                    ("Si aplazas:", "si_aplazas")):
                if s.startswith(etiqueta):
                    campos[clave] = s[len(etiqueta):].strip()
        for clave, valor in campos.items():
            if len(valor) > 300:
                err("ejemplo %d: %s mide %d > 300" % (k, clave, len(valor)))

    # P2-2: nombre ⊆ id del esquema; id con la clave completa.
    id_pat = schema["properties"]["peticiones"]["items"]["properties"]["id"]["pattern"]
    id_chars = char_class(id_pat)
    m = re.search(r"`nombre` es una etiqueta para el aviso \(`(\^[^`]+\$)`\)", text)
    if not m:
        err("D5: no encuentro el patrón de `nombre`")
    else:
        nombre_chars = char_class(m.group(1)) or set()
        fuera = sorted(nombre_chars - (id_chars or set()))
        if fuera:
            err("D5: `nombre` admite %r, que el id de peticiones.schema.json no admite" % "".join(fuera))
    idm = re.search(r"id `(dependencias-[^`]+)`", text)
    if not idm:
        err("D7: no encuentro la plantilla del id")
    elif not re.search(r"<huella>|sha256", idm.group(1) + text[idm.end():idm.end() + 400]):
        err("D7: el id no distingue la clave completa (aviso, paquete, versión)")

    # P2-3: conservar vigentes y AC de tercera pasada.
    if not re.search(r"se conservan hasta su `caduca`", text):
        err("D7: no fija que las peticiones vigentes de `dependencias-` se conservan hasta su `caduca`")
    if not re.search(r"\| AC-\d+ \|[^\n]*tercera pasada[^\n]*vigente", text):
        err("falta el AC de tercera pasada con la petición del día 1 aún vigente")

    for e in ERR:
        print(e, file=sys.stderr)
    return 1 if ERR else 0


if __name__ == "__main__":
    sys.exit(main())
