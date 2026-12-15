#!/usr/bin/env bash
set -uo pipefail
# dome-grant.sh — Concesión diaria de lectura de una cúpula N2 (SE-436 S5b, enmienda 2026-12-03).
#
# Uso: bash scripts/dome-grant.sh <cúpula> [horas]
#
# Crea ~/.savia/dome-grants/<cúpula>.json (directorio 0700, fichero 0600) para que el guard de cúpulas
# (.claude/hooks/dome-guard.sh y su gemelo de savia-gates) deje de preguntar por cada lectura de esa cúpula.
#   - Solo cúpulas N2 del registro fusionado. N3 o superior nunca; N1 no la necesita.
#   - Horas: entero de 1 a 16 (por defecto 16); la caducidad se recorta a las 23:59:59 del día de emisión.
#   - Solo de lectura: escribir en una cúpula sigue preguntando (propuesta: «Guardar como nota»).
#
# Este guion está pensado para la lista `ask` de permisos: aprobar el aviso es el acto humano de la concesión,
# igual que `merge-sprint.sh grant`. Las reglas `deny` de Edit, Write y Bash sobre ~/.savia/dome-grants/ (formato
# `//**/`) y el guard reducen las vías por las que el motor podría crearla; no las cierran (un intérprete o una ruta
# construida escapan): esa garantía es del sandbox o del modo mediado. Las reglas las añade la persona, no este guion.
#
# Pruebas: SAVIA_DOME_GRANTS_DIR (directorio), SAVIA_DOME_GRANT_NOW (reloj), SAVIA_SPACE_DOMES_FILE (registro).
# La validación es la del guard (dome_guard.active_grants): no deja un fichero que el guard luego ignore.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "dome-grant: python3 no disponible" >&2; exit 1; }

exec python3 -I - "$ROOT" "$@" <<'PY'
import datetime
import getpass
import os
import sys

root, args = sys.argv[1], sys.argv[2:]
sys.path.insert(0, os.path.join(root, ".claude/hooks/lib"))
import dome_guard as dg  # noqa: E402


def fail(msg: str) -> None:
    print(f"dome-grant: {msg}", file=sys.stderr)
    sys.exit(1)


if not 1 <= len(args) <= 2:
    fail("uso: bash scripts/dome-grant.sh <cúpula> [horas]")
dome_id = args[0]
hours = 16
if len(args) == 2:
    if not (args[1].isascii() and args[1].isdigit() and len(args[1]) <= 2) or not 1 <= int(args[1]) <= 16:
        fail("las horas son un entero de 1 a 16")
    hours = int(args[1])
if not dg.GRANT_ID_RE.fullmatch(dome_id):
    fail("el nombre de la cúpula no es un nombre simple (letras, cifras, «_», «.» y «-»)")

file, required = dg.registry_file(root)
registry = dg.load_registry(file, required)
if "error" in registry:
    fail(f"registro de cúpulas ilegible ({registry['error']})")
dome = next((d for d in registry["domes"] if d["id"] == dome_id), None)
if dome is None:
    fail(f"la cúpula «{dome_id}» no está en el registro")
if dome["level"] >= 3:
    fail(f"la cúpula «{dome_id}» es {dg.level_name(dome['level'])}: N3 o superior no se concede nunca")
if dome["level"] != 2:
    fail(f"la cúpula «{dome_id}» es {dg.level_name(dome['level'])}: no pregunta, no necesita concesión")

env = dict(os.environ)
now = dg.grant_now(env)
if env.get(dg.GRANTS_DIR_ENV) and env.get("SAVIA_DOME_GRANT_EPOCH", "").isdigit():  # solo pruebas: instante real exacto
    now = float(env["SAVIA_DOME_GRANT_EPOCH"])
if now is None:
    fail("el reloj de pruebas no es una fecha válida")
fmt = "%Y-%m-%dT%H:%M:%S"
start = datetime.datetime.fromtimestamp(int(now))
end_of_day = start.replace(hour=23, minute=59, second=59)
# Horas reales, no de reloj de pared: el día que se atrasa la hora, 16 h de pared son 17 reales y el guard las rechaza.
expires = min(datetime.datetime.fromtimestamp(int(now) + hours * 3600), end_of_day)
# El fichero guarda hora local sin zona: en la hora que se repite el guard relee la primera. Se mide lo que el guard
# va a leer (no lo que se quiso escribir) y se recorta la caducidad hasta que lo releído quepa en las horas pedidas.
start_read = dg.grant_time(start.strftime(fmt))
if start_read is None:
    fail("la hora de emisión no se puede escribir sin ambigüedad")
limit = min(hours * 3600, dg.GRANT_MAX_SECONDS)
for _ in range(4):
    expires_read = dg.grant_time(expires.strftime(fmt))
    if expires_read is None:
        fail("la hora de caducidad no existe en el horario local")
    excess = (expires_read - start_read) - limit
    if excess <= 0 and expires_read > now:
        break
    expires = expires - datetime.timedelta(seconds=max(excess, 1))
else:
    fail("no hay una caducidad que el guard lea sin ambigüedad")
if expires <= start:
    fail("queda menos de un segundo del día de hoy")
body = {"cupula": dome_id, "nivel": "N2", "emitida": start.strftime(fmt), "caduca": expires.strftime(fmt),
        "emisor": f"{getpass.getuser()} (dome-grant.sh)"}

directory = dg.grants_dir(env)
uid = os.geteuid()
if not os.path.lexists(directory):
    os.makedirs(directory, mode=0o700)
    os.chmod(directory, 0o700)
if not dg.grant_dir_ok(directory, uid):
    fail(f"{directory} no es un directorio propio sin escritura de grupo ni de otros (ni un enlace)")

import json  # noqa: E402

final = os.path.join(directory, dome_id + ".json")
tmp = os.path.join(directory, f".{dome_id}.tmp.{os.getpid()}")
fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(json.dumps(body, ensure_ascii=False) + "\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(tmp, final)
except BaseException:
    try:
        os.unlink(tmp)
    except OSError:
        pass
    raise
if env.get("SAVIA_DOME_GRANT_EPOCH", "").isdigit() and env.get(dg.GRANTS_DIR_ENV):  # el reloj de pruebas no expresa la hora repetida
    written = dg.read_grant(final, uid)
    ok = dg.grant_valid(dome_id, written, now)
else:
    ok = dome_id in dg.active_grants([dome], env)
if not ok:
    try:
        os.unlink(final)
    except OSError:
        pass
    fail("el guard no aceptaría la concesión que se acaba de escribir; se ha borrado")
print(f"Concesión de lectura de «{dome_id}» (N2) hasta {body['caduca']}. Fichero: {final}")
print("Solo lectura: escribir en la cúpula sigue preguntando.")
PY
