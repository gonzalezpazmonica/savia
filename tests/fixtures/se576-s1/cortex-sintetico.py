"""Cortex sintético para las pruebas de SE-576 S1: observe, export y revoke sobre un JSON.

No es Cortex. Imita lo que el adaptador usa: clave de repetición, texto, versión 1/2.
El modo de fallo se lee del fichero $CORTEX_FALSO_MODO: observe-error, observe-perdida
(escribe y contesta error), observe-fantasma (contesta bien y no escribe), export-error,
export-cuelga, export-basura.
"""
import json
import os
import sys
import time
import uuid

op, scope, db = sys.argv[1:4]
modo = ""
if os.path.exists(os.environ.get("CORTEX_FALSO_MODO", "")):
    with open(os.environ["CORTEX_FALSO_MODO"]) as f:
        modo = f.read().strip()
datos = {"records": [], "claves": {}}
if os.path.exists(db):
    with open(db) as f:
        datos = json.load(f)
entrada = json.load(sys.stdin)


def guarda():
    with open(db, "w") as f:
        json.dump(datos, f)


# S2: `lento` tarda 0,6 s por orden; `find` cuenta palabras comunes; `find-error` falla.
if modo == "lento":
    time.sleep(0.6)
if op == "find":
    if modo == "find-error":
        sys.exit(1)
    pedidas = {x for x in entrada["query"].split() if len(x) > 3}
    halladas = [{"record_id": r["id"]} for r in datos["records"]
                if r["version"] == 1 and pedidas & set(r["text"].lower().split())]
    print(json.dumps({"hits": halladas[:entrada["limit"]], "truncated": len(halladas) > entrada["limit"]}))
elif op == "export":
    if modo == "export-error":
        sys.exit(1)
    if modo == "export-cuelga":
        time.sleep(30)
    if modo == "export-basura":
        print("esto no es JSON")
        sys.exit(0)
    print(json.dumps({"records": datos["records"]}))
elif op == "observe":
    if modo == "observe-error":
        sys.exit(1)
    clave = entrada["idempotency_key"]
    carga = [entrada["source_ref"], entrada["observed_at"], entrada["text"]]
    previo = datos["claves"].get(clave)
    if previo:
        if previo["carga"] != carga:
            sys.exit(1)
        print(json.dumps(previo["recibo"]))
        sys.exit(0)
    recibo = {"record_id": str(uuid.uuid4()), "version": 1}
    if modo != "observe-fantasma":
        datos["records"].append({"id": recibo["record_id"], "version": 1, "text": entrada["text"],
                                 "source_ref": entrada["source_ref"], "observed_at": entrada["observed_at"],
                                 "recorded_at": "2026-12-24T12:00:00.000Z", "withdrawn_at": None})
        datos["claves"][clave] = {"carga": carga, "recibo": recibo}
        guarda()
    if modo == "observe-perdida":
        sys.exit(1)
    print(json.dumps(recibo))
elif op == "revoke":
    for r in datos["records"]:
        if r["id"] == entrada["record_id"]:
            r.update(version=2, text=None, withdrawn_at="2026-12-24T13:00:00.000Z")
    guarda()
    print("{}")
else:
    sys.exit(2)
