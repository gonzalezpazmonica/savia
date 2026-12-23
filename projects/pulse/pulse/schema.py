"""Validador mínimo de un subconjunto de JSON Schema, sin dependencias.

Los esquemas de `schemas/` son la única fuente de verdad del contrato: los lee
este validador y puede leerlos Soul. Fail-closed: una palabra clave que el
validador no soporta lanza `SchemaNoSoportado`; nunca se ignora en silencio.
"""
import datetime as dt
import json
import math
import os
import re

SCHEMAS_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "schemas")

_ANNOTATIONS = {"title", "description"}
_SUPPORTED = _ANNOTATIONS | {
    "type", "required", "properties", "enum", "const", "pattern", "minLength",
    "maxLength", "minimum", "maximum", "items", "maxItems", "minItems", "allOf", "if", "then", "format",
}
_FORMATS = {"date-time": "%Y-%m-%dT%H:%M:%SZ"}  # UTC con segundos: la única forma del contrato


class SchemaNoSoportado(Exception):
    pass


def load_schema(name):
    with open(os.path.join(SCHEMAS_DIR, name + ".schema.json"), encoding="utf-8") as fh:
        sch = json.load(fh)
    check_supported(sch)  # fail-closed al cargar, no solo en las ramas que visite un documento
    return sch


_TYPES = {"object", "array", "string", "boolean", "integer", "number"}


def check_supported(schema, path="$"):
    """Recorre TODO el esquema (también `then`, `properties` e `items` anidados) y lanza
    `SchemaNoSoportado` ante una palabra clave, tipo o formato que el validador no soporta.
    `validate` solo lo descubre en las ramas que un documento concreto visita."""
    if not isinstance(schema, dict):
        raise SchemaNoSoportado(path + ": un esquema debe ser un objeto")
    unknown = set(schema) - _SUPPORTED
    if unknown:
        raise SchemaNoSoportado(path + ": palabras clave no soportadas: " + ", ".join(sorted(unknown)))
    if "type" in schema and schema["type"] not in _TYPES:
        raise SchemaNoSoportado(path + ": tipo " + repr(schema["type"]))
    if "format" in schema and schema["format"] not in _FORMATS:
        raise SchemaNoSoportado(path + ": formato " + repr(schema["format"]))
    for key, sub in schema.get("properties", {}).items():
        check_supported(sub, path + ".properties." + key)
    if "items" in schema:
        check_supported(schema["items"], path + ".items")
    for i, sub in enumerate(schema.get("allOf", [])):
        check_supported(sub, "%s.allOf[%d]" % (path, i))
    for key in ("if", "then"):
        if key in schema:
            check_supported(schema[key], path + "." + key)


def _type_ok(value, tname):
    if tname == "object":
        return isinstance(value, dict)
    if tname == "array":
        return isinstance(value, list)
    if tname == "string":
        return isinstance(value, str)
    if tname == "boolean":
        return isinstance(value, bool)
    if tname == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if tname == "number":  # NaN e infinito no son números del contrato
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
    raise SchemaNoSoportado("tipo " + repr(tname))


_CANONICA = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]Z")


_DIAS = {}  # "AAAA-MM-DD" -> existe; un registro tiene pocos días distintos


def _dia_existe(dia):
    if dia not in _DIAS:
        try:
            dt.date(int(dia[:4]), int(dia[5:7]), int(dia[8:]))
            _DIAS[dia] = True
        except ValueError:
            _DIAS[dia] = False
    return _DIAS[dia]


def _fecha_ok(value, fmt):
    """Lo mismo que `strptime`, sin su coste en la forma canónica del contrato."""
    if fmt == _FORMATS["date-time"] and _CANONICA.fullmatch(value):
        return _dia_existe(value[:10])
    try:
        dt.datetime.strptime(value, fmt)
    except ValueError:
        return False
    return True


def _solo_cadenas(schema):
    """True si el nodo solo admite cadenas y cabe entero en una expresión."""
    keys = set(schema) - _ANNOTATIONS
    if schema.get("type") == "string":
        return keys <= {"type", "pattern", "minLength", "maxLength", "format", "enum", "const"}
    return keys == {"enum"} and all(type(e) is str for e in schema["enum"])


def _discriminante(rama):
    """(propiedad, valores) si el `if` de la rama es «propiedad obligatoria con const o enum de cadenas»."""
    cond = rama.get("if", {})
    props = cond.get("properties", {})
    if set(cond) != {"properties", "required"} or len(props) != 1 or cond["required"] != list(props):
        return None
    (key, sub), = props.items()
    if set(sub) not in ({"const"}, {"enum"}):
        return None
    valores = [sub["const"]] if "const" in sub else sub["enum"]
    return (key, set(valores)) if all(type(v) is str for v in valores) else None


class _Compilador:
    """Escribe una función plana por objeto del esquema, para no recorrerlo en cada registro.

    El código generado solo contiene identificadores propios: todo valor del esquema
    entra como objeto en el entorno, nunca como texto del código.
    """

    def __init__(self):
        self.env = {"_type_ok": _type_ok, "_fecha_ok": _fecha_ok, "_falta": object()}

    def ref(self, objeto):
        name = "c%d" % len(self.env)
        self.env[name] = objeto
        return name

    def terminos(self, schema, v):
        """Condiciones de cadena sobre `v`, ya sabido que es `str`."""
        out = []
        if "const" in schema:
            out.append("type(%s) is str and %s == %s" % (v, v, self.ref(schema["const"])))
        if "enum" in schema:
            out.append("type(%s) is str and %s in %s" % (v, v, self.ref(frozenset(e for e in schema["enum"] if type(e) is str))))
        if "pattern" in schema:
            out.append("%s(%s) is not None" % (self.ref(re.compile(schema["pattern"]).fullmatch), v))
        if "minLength" in schema:
            out.append("len(%s) >= %s" % (v, self.ref(schema["minLength"])))
        if "maxLength" in schema:
            out.append("len(%s) <= %s" % (v, self.ref(schema["maxLength"])))
        if "format" in schema:
            out.append("_fecha_ok(%s, %s)" % (v, self.ref(_FORMATS[schema["format"]])))
        return out

    def expresion(self, schema, v):
        if _solo_cadenas(schema):
            return " and ".join(["isinstance(%s, str)" % v] + self.terminos(schema, v))
        return "%s(%s)" % (self.funcion(schema), v)

    def funcion(self, schema):
        lines = []

        def exigir(cond, sangria=""):
            lines.append(sangria + "if not (%s): return False" % cond)

        if "type" in schema:
            exigir("_type_ok(v, %s)" % self.ref(schema["type"]))
        if "const" in schema:
            c = self.ref(schema["const"])
            exigir("v == %s and type(v) is type(%s)" % (c, c))
        if "enum" in schema:
            exigir("any(v == e and type(v) is type(e) for e in %s)" % self.ref(schema["enum"]))
        cadena = self.terminos({k: x for k, x in schema.items() if k not in ("const", "enum")}, "v")
        if cadena:
            exigir("not isinstance(v, str) or (%s)" % " and ".join(cadena))
        numero = ["not v %s %s" % (op, self.ref(schema[k]))
                  for k, op in (("minimum", "<"), ("maximum", ">")) if k in schema]
        if numero:
            exigir("not isinstance(v, (int, float)) or isinstance(v, bool) or (%s)" % " and ".join(numero))
        required = frozenset(schema.get("required", []))
        props = schema.get("properties", {})
        if required or props:
            lines.append("if isinstance(v, dict):")
            if required:
                exigir("v.keys() >= %s" % self.ref(required), " ")
            for key, sub in props.items():
                lines.append(" x = v.get(%s, _falta)" % self.ref(key))
                exigir("x is _falta or (%s)" % self.expresion(sub, "x"), " ")
        lista = ["len(v) %s %s" % (op, self.ref(schema[k]))
                 for k, op in (("minItems", ">="), ("maxItems", "<=")) if k in schema]
        if "items" in schema:
            lista.append("all(map(%s, v))" % self.funcion(schema["items"]))
        if lista:
            exigir("not isinstance(v, list) or (%s)" % " and ".join(lista))
        por_clave = {}
        for sub in schema.get("allOf", []):
            if "if" not in sub:
                exigir("%s(v)" % self.funcion(sub))
                continue
            then = self.funcion(sub.get("then", {}))
            disc = _discriminante(sub)
            if disc:
                por_clave.setdefault(disc[0], []).append((disc[1], self.env[then]))
            else:
                exigir("not %s(v) or %s(v)" % (self.funcion(sub["if"]), then))
        for key, ramas in por_clave.items():
            tabla = {}
            for valores, then in ramas:
                for valor in valores:
                    tabla.setdefault(valor, []).append(then)
            # Las ramas se eligen por el valor de `key`, sin evaluarlas una por una.
            lines.append("if isinstance(v, dict):")
            lines.append(" x = v.get(%s)" % self.ref(key))
            lines.append(" if type(x) is str:")
            lines.append("  for then in %s.get(x, ()):" % self.ref(tabla))
            exigir("then(v)", "   ")
            lines.append("else:")  # como en `validate`: sin objeto, el `if` no falla y se aplican todas
            exigir("all(then(v) for then in %s)" % self.ref([then for _, then in ramas]), " ")
        name = "f%d" % len(self.env)
        src = "def %s(v):\n%s" % (name, "".join(" %s\n" % line for line in lines + ["return True"]))
        self.env[name] = None
        exec(compile(src, "<esquema>", "exec"), self.env)
        return name


def compile_schema(schema):
    """Predicado `valor -> bool` equivalente a `not validate(valor, schema)`.

    Solo sirve para aceptar deprisa: quien recibe False pregunta a `validate`, que es
    la autoridad y da el motivo. Fail-closed igual que él ante un esquema no soportado.
    """
    check_supported(schema)
    c = _Compilador()
    return c.env[c.funcion(schema)]


def validate(value, schema, path="$"):
    """Devuelve la lista de errores (vacía = válido)."""
    unknown = set(schema) - _SUPPORTED
    if unknown:
        raise SchemaNoSoportado("palabras clave no soportadas: " + ", ".join(sorted(unknown)))
    errors = []
    if "format" in schema and schema["format"] not in _FORMATS:
        raise SchemaNoSoportado("formato " + repr(schema["format"]))
    if "type" in schema and not _type_ok(value, schema["type"]):
        return [path + ": se esperaba " + schema["type"]]
    if "const" in schema and (value != schema["const"] or type(value) is not type(schema["const"])):
        errors.append(path + ": debe valer " + json.dumps(schema["const"]))
    if "enum" in schema and not any(value == e and type(value) is type(e) for e in schema["enum"]):
        errors.append(path + ": fuera del conjunto cerrado " + json.dumps(schema["enum"]))
    if isinstance(value, str):
        if "pattern" in schema and re.fullmatch(schema["pattern"], value) is None:
            errors.append(path + ": no cumple el patrón")
        if "minLength" in schema and len(value) < schema["minLength"]:
            errors.append(path + ": demasiado corto")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            errors.append(path + ": demasiado largo")
        if "format" in schema:
            try:  # la forma la mira el patrón; aquí, que la fecha exista (no 2026-02-30)
                dt.datetime.strptime(value, _FORMATS[schema["format"]])
            except ValueError:
                errors.append(path + ": fecha imposible")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            errors.append(path + ": por debajo del mínimo")
        if "maximum" in schema and value > schema["maximum"]:
            errors.append(path + ": por encima del máximo")
    if isinstance(value, dict):
        for key in schema.get("required", []):
            if key not in value:
                errors.append(path + ": falta " + key)
        for key, sub in schema.get("properties", {}).items():
            if key in value:
                errors.extend(validate(value[key], sub, path + "." + key))
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            errors.append(path + ": faltan elementos")
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            errors.append(path + ": demasiados elementos")
        if "items" in schema:
            for i, item in enumerate(value):
                errors.extend(validate(item, schema["items"], "%s[%d]" % (path, i)))
    for sub in schema.get("allOf", []):
        if "if" in sub:
            if not validate(value, sub["if"], path):
                errors.extend(validate(value, sub.get("then", {}), path))
        else:
            errors.extend(validate(value, sub, path))
    return errors
