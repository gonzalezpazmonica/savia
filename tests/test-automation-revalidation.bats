#!/usr/bin/env bats
# SE-460 S1+S2 — `approve` y revalidacion en run, execute y run-due.
# Ref: docs/specs/SE-460-revalidated-reactivation-context.spec.md
# Codigo: scripts/automations/seal.py, scripts/savia-automations.sh
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="scripts/savia-automations.sh"
  CLI="$REPO_ROOT/$SCRIPT"
  WORK="$(mktemp -d -p "$BATS_TEST_TMPDIR")"
  export HOME="$WORK/home"
  export SAVIA_AUTOMATIONS_DIR="$WORK/automations"
  export SAVIA_AUTOMATIONS_OUTPUT="$WORK/output"
  export TZ="Europe/Madrid"
  mkdir -p "$HOME"
}

teardown() { rm -rf "$WORK"; }

create_task() { # extra args...
  run bash "$CLI" create --name fx --schedule "0 9 * * 1-5" --instructions "genera out.md" "$@"
  [ "$status" -eq 0 ]
  TASK_ID=$(printf '%s\n' "$output" | sed -n 's/^created \([^:]*\):.*/\1/p')
  [ -n "$TASK_ID" ]
}

edit_task() { # <python sobre t>
  python3 - "$SAVIA_AUTOMATIONS_DIR/tasks.json" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for t in d:
    exec(sys.argv[2])
json.dump(d, open(sys.argv[1], "w"))
PY
}

@test "AC1: aprobada como owner y sin cambios, run y execute la registran" {
  create_task --origin owner
  run bash "$CLI" approve "$TASK_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"genera out.md"* ]]
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"recorded"* ]]
  run bash "$CLI" execute "$TASK_ID"
  [ "$status" -eq 0 ]
}

@test "AC2: instrucciones cambiadas tras aprobar -> blocked_revalidation huella, exit 1, sin salida" {
  create_task --origin owner
  bash "$CLI" approve "$TASK_ID" >/dev/null
  edit_task 't["instructions"] = "otra"'
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"blocked_revalidation"* ]]
  [[ "$output" == *"error: huella"* ]]
  [ ! -e "$SAVIA_AUTOMATIONS_OUTPUT/$TASK_ID" ]
  run bash "$CLI" history "$TASK_ID"
  [[ "$output" == *"[✗]"*"blocked_revalidation"* ]]
}

@test "AC3: --valid-until en el pasado -> caducada" {
  create_task --origin owner
  bash "$CLI" approve "$TASK_ID" --valid-until 2000-01-01 >/dev/null
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: caducada"* ]]
}

@test "D2: sin --valid-until la aprobacion caduca a los 90 dias" {
  create_task --origin owner
  bash "$CLI" approve "$TASK_ID" >/dev/null
  run bash "$CLI" show "$TASK_ID"
  python3 - "$output" <<'PY'
import json, sys
from datetime import datetime, timezone
d = json.loads(sys.argv[1])
dias = (datetime.fromisoformat(d["valid_until"]) - datetime.now(timezone.utc)).total_seconds() / 86400
assert 89.9 < dias <= 90, dias
PY
}

@test "AC4: sin --origin queda bloqueada aunque se apruebe, hasta reaprobar como owner" {
  create_task
  run bash "$CLI" approve "$TASK_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"seguira bloqueada"* ]]
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: origen"* ]]
  bash "$CLI" approve "$TASK_ID" --origin owner >/dev/null
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 0 ]
}

@test "AC5: tarea en formato antiguo se lista sin error y run-due la bloquea" {
  mkdir -p "$SAVIA_AUTOMATIONS_DIR"
  cat > "$SAVIA_AUTOMATIONS_DIR/tasks.json" <<'JSON'
[{"id":"old1","name":"antigua","instructions":"x","schedule":{"kind":"cron","cron":"0 9 * * *"},
  "next_run":"2020-01-01T00:00:00+00:00"}]
JSON
  run bash "$CLI" list
  [ "$status" -eq 0 ]
  run bash "$CLI" run-due
  [ "$status" -eq 0 ]
  [[ "$output" == *"run-due old1 (antigua): blocked_revalidation"* ]]
  [[ "$output" == *"error: huella"* ]]
  [ ! -e "$SAVIA_AUTOMATIONS_OUTPUT/old1" ]
}

@test "once bloqueada: approve la rearma y run-due la ejecuta una sola vez" {
  run bash "$CLI" create --name unica --schedule "2020-01-01T10:00:00" --instructions x --origin owner
  id=$(printf '%s\n' "$output" | sed -n 's/^created \([^:]*\):.*/\1/p')
  run bash "$CLI" run-due
  [[ "$output" == *"blocked_revalidation"* ]]
  bash "$CLI" approve "$id" >/dev/null
  run bash "$CLI" run-due
  [[ "$output" == *"run-due $id (unica): recorded"* ]]
  run bash "$CLI" run-due
  [[ "$output" == *"no due tasks"* ]]
}

@test "approve: origen invalido, fecha ilegible y tarea inexistente fallan sin sellar" {
  create_task --origin owner
  run bash "$CLI" approve "$TASK_ID" --origin system
  [ "$status" -eq 2 ]
  run bash "$CLI" approve "$TASK_ID" --valid-until manana
  [ "$status" -eq 2 ]
  run bash "$CLI" approve nope
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.savia/automations/seal.key" ]
}

@test "edge: empty seal key bloquea la tarea ya aprobada con huella" {
  create_task --origin owner
  bash "$CLI" approve "$TASK_ID" >/dev/null
  : > "$HOME/.savia/automations/seal.key"
  PYTHONPATH="$REPO_ROOT/scripts" python3 - <<'PY'
import os
from automations import seal
from automations.store import TaskStore
store = TaskStore(os.environ["SAVIA_AUTOMATIONS_DIR"])
task = store.all()[0]
task.approved_hmac = seal._mac(b"", task)  # sello falsificado con la clave vacia
store.save(task)
PY
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: huella"* ]]
}

@test "edge: tasks.json empty (0 bytes) -> run-due sin tareas y sin crear clave" {
  mkdir -p "$SAVIA_AUTOMATIONS_DIR"
  : > "$SAVIA_AUTOMATIONS_DIR/tasks.json"
  run bash "$CLI" run-due
  [ "$status" -eq 0 ]
  [[ "$output" == *"no due tasks"* ]]
  [ ! -e "$HOME/.savia/automations/seal.key" ]
}

@test "edge: valid_until null con sello valido -> caducada" {
  create_task --origin owner
  bash "$CLI" approve "$TASK_ID" >/dev/null
  PYTHONPATH="$REPO_ROOT/scripts" python3 - <<'PY'
import os
from automations import seal
from automations.store import TaskStore
store = TaskStore(os.environ["SAVIA_AUTOMATIONS_DIR"])
task = store.all()[0]
seal.approve(task, approved_by="t", valid_until=None)
store.save(task)
PY
  run bash "$CLI" run "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error: caducada"* ]]
}

create_once() { # crea una puntual vencida y aprobada; deja el id en TASK_ID
  run bash "$CLI" create --name unica --schedule "2020-01-01T10:00:00" --instructions x --origin owner
  [ "$status" -eq 0 ]
  TASK_ID=$(printf '%s\n' "$output" | sed -n 's/^created \([^:]*\):.*/\1/p')
  bash "$CLI" approve "$TASK_ID" >/dev/null
}

@test "once ya ejecutada y bloqueada despues: approve no la rearma" {
  create_once
  run bash "$CLI" run-due
  [[ "$output" == *"recorded"* ]]
  edit_task 't["instructions"] = "otra"'
  run bash "$CLI" run "$TASK_ID"
  [[ "$output" == *"blocked_revalidation"* ]]
  run bash "$CLI" approve "$TASK_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no se rearma"* ]]
  run bash "$CLI" run-due
  [[ "$output" == *"no due tasks"* ]]
}

@test "once con historial ilegible o incompleto (missing): approve no la rearma" {
  create_once
  run bash "$CLI" run-due
  [[ "$output" == *"recorded"* ]]
  for f in "$SAVIA_AUTOMATIONS_DIR/runs/$TASK_ID"/*.json; do : > "$f"; done
  edit_task 't["instructions"] = "otra"'
  run bash "$CLI" run "$TASK_ID"
  [[ "$output" == *"blocked_revalidation"* ]]
  bash "$CLI" approve "$TASK_ID" >/dev/null
  run bash "$CLI" run-due
  [[ "$output" == *"no due tasks"* ]]
}

@test "approve: opcion mal escrita (invalid) sale con 2 y no sella" {
  create_task --origin owner
  run bash "$CLI" approve "$TASK_ID" --valid-untl 2020-01-01
  [ "$status" -eq 2 ]
  [[ "$output" == *"--valid-untl"* ]]
  [ ! -e "$HOME/.savia/automations/seal.key" ]
}

assert_key_error() { # approve falla con mensaje, sin traza y sin sellar
  run bash "$CLI" approve "$TASK_ID"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no se pudo sellar"* ]]
  [[ "$output" != *"Traceback"* ]]
  run bash "$CLI" show "$TASK_ID"
  [[ "$output" == *'"approved_hmac": null'* ]]
}

@test "approve: clave corta (invalid) falla con mensaje y sin sellar" {
  create_task --origin owner
  mkdir -p "$HOME/.savia/automations"
  printf 'corta' > "$HOME/.savia/automations/seal.key"
  assert_key_error
}

@test "approve: clave ilegible (error) falla con mensaje y sin sellar" {
  create_task --origin owner
  mkdir -p "$HOME/.savia/automations/seal.key"
  assert_key_error
}

@test "approve: directorio de la clave no creable (error) falla con mensaje" {
  create_task --origin owner
  : > "$HOME/.savia"
  assert_key_error
}

@test "docs: la guia de uso no deja sin approve a quien crea tareas (missing)" {
  doc="$REPO_ROOT/docs/readme/04-uso-sprint-informes.md"
  grep -q '^| `approve <task-id>' "$doc"
  grep -q 'savia-automations.sh approve' "$doc"
  grep -q -- '--origin owner' "$doc"
}
