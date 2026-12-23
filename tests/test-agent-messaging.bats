#!/usr/bin/env bats
# Skill agent-messaging — bus local agente→agente con receipts (SE-347 lección PMA).
# Ref: docs/propuestas/SE-376 quality debt burn-down; skill .claude/skills/agent-messaging/SKILL.md

SCRIPT="scripts/agent-messaging.sh"

setup() {
  cd "$(dirname "$BATS_TEST_FILENAME")/.." || exit 1
  TMPD=$(mktemp -d)
  export SAVIA_MSG_DIR="$TMPD/msg"
}

teardown() {
  rm -rf "$TMPD"
  unset SAVIA_MSG_DIR
}

@test "script es estricto (set -uo pipefail) y sintácticamente válido" {
  bash -n "$SCRIPT"
  grep -q 'set -uo pipefail' "$SCRIPT"
}

@test "send entrega en inbox y ledger con receipt queued y devuelve solo el id" {
  run bash "$SCRIPT" send --to worker --role child --message "hola" --from lead
  [ "$status" -eq 0 ]
  local id; id=$(printf '%s\n' "$output" | head -1)
  [[ "$id" == m-* ]]
  python3 -c "import json,sys; d=json.loads(open(sys.argv[1]).readline()); assert d['id']==sys.argv[2] and d['status']=='queued' and d['role']=='child' and d['from']=='lead'" \
    "$SAVIA_MSG_DIR/inbox/worker.jsonl" "$id"
  grep -q "\"id\":\"$id\"" "$SAVIA_MSG_DIR/ledger.jsonl"
}

@test "list muestra el mensaje y --unread lo oculta tras ack" {
  local id; id=$(bash "$SCRIPT" send --to worker --message "tarea 1" 2>/dev/null)
  run bash "$SCRIPT" list --inbox worker
  [[ "$output" == *"tarea 1"* ]]
  run bash "$SCRIPT" ack --id "$id"
  [ "$status" -eq 0 ]
  [[ "$output" == *"-> read"* ]]
  run bash "$SCRIPT" list --inbox worker --unread
  [[ "$output" == *"sin mensajes pendientes"* ]]
}

@test "ack actualiza el receipt canónico del ledger (status read + ack_at)" {
  local id; id=$(bash "$SCRIPT" send --to worker --message "x" 2>/dev/null)
  bash "$SCRIPT" ack --id "$id" >/dev/null
  run bash "$SCRIPT" status --id "$id"
  [ "$status" -eq 0 ]
  [[ "$output" == *"status=read"* ]]
  [[ "$output" != *"ack_at= "* ]]
}

@test "broadcast copia el mensaje en todas las inbox conocidas con su destinatario" {
  bash "$SCRIPT" send --to a --message "init" >/dev/null 2>&1
  bash "$SCRIPT" send --to b --message "init" >/dev/null 2>&1
  run bash "$SCRIPT" send --to all --broadcast --role steer --message "parad"
  [ "$status" -eq 0 ]
  grep -q '"to":"a".*"message":"parad"' "$SAVIA_MSG_DIR/inbox/a.jsonl"
  grep -q '"to":"b".*"message":"parad"' "$SAVIA_MSG_DIR/inbox/b.jsonl"
}

@test "role inválido se rechaza sin escribir nada" {
  run bash "$SCRIPT" send --to worker --role admin --message "x"
  [ "$status" -eq 2 ]
  [ ! -e "$SAVIA_MSG_DIR/ledger.jsonl" ]
}

@test "empty message o sin --to se rechaza con exit 2" {
  run bash "$SCRIPT" send --to worker --message ""
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" send --message "x"
  [ "$status" -eq 2 ]
}

@test "receptor con separadores de ruta se rechaza (sin escritura fuera de inbox)" {
  run bash "$SCRIPT" send --to "../escape" --message "x"
  [ "$status" -eq 2 ]
  [ ! -e "$SAVIA_MSG_DIR/escape.jsonl" ]
  run bash "$SCRIPT" send --to "a/b" --message "x"
  [ "$status" -eq 2 ]
}

@test "mensaje con tabulador y comillas produce JSONL válido y listable" {
  run bash "$SCRIPT" send --to worker --message $'col1\tcol2 "citado" \\ fin'
  [ "$status" -eq 0 ]
  python3 -c "import json,sys; [json.loads(l) for l in open(sys.argv[1])]" "$SAVIA_MSG_DIR/inbox/worker.jsonl"
  run bash "$SCRIPT" list --inbox worker
  [ "$status" -eq 0 ]
  [[ "$output" == *"citado"* ]]
}

@test "ack y status de id nonexistent fallan con exit distinto de 0" {
  bash "$SCRIPT" send --to worker --message "x" >/dev/null 2>&1
  run bash "$SCRIPT" ack --id m-nonexistent
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" status --id m-nonexistent
  [ "$status" -ne 0 ]
  [[ "$output" == *"no encontrado"* ]]
}

@test "list de inbox vacía o zero mensajes no falla" {
  run bash "$SCRIPT" list --inbox nadie
  [ "$status" -eq 0 ]
  [[ "$output" == *"sin mensajes"* ]]
}

@test "status --id con código Python inyectado se rechaza y no ejecuta nada (auditoría P1)" {
  bash "$SCRIPT" send --to worker --message "x" >/dev/null 2>&1
  local marca="$TMPD/INYECTADO"
  run bash "$SCRIPT" status --id ".*' or __import__('os').system('touch $marca') or '\\|.*"
  [ "$status" -eq 2 ]
  [ ! -e "$marca" ]
  run bash "$SCRIPT" status --id ".*' or print('INJECTED') or '\\|.*"
  [[ "$output" != *INJECTED* ]]
}

@test "status con id legítimo sigue funcionando tras validar la lista blanca" {
  local id; id=$(bash "$SCRIPT" send --to worker --message "x" 2>/dev/null)
  run bash "$SCRIPT" status --id "$id"
  [ "$status" -eq 0 ]
  [[ "$output" == *"status=queued"* ]]
}

@test "list --inbox con escape de ruta no lee bandejas ajenas (auditoría P1)" {
  bash "$SCRIPT" send --to worker-b --message "secreto-b" >/dev/null 2>&1
  run bash "$SCRIPT" list --inbox "../inbox/worker-b"
  [ "$status" -eq 2 ]
  [[ "$output" != *"secreto-b"* ]]
  run bash "$SCRIPT" list --inbox "a/b"
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" list --inbox ".."
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" list --inbox ".oculta"
  [ "$status" -eq 2 ]
}

@test "list --inbox por enlace simbólico fuera del directorio de bandejas se rechaza" {
  mkdir -p "$TMPD/fuera" "$SAVIA_MSG_DIR/inbox"
  printf '%s\n' '{"id":"m-1","from":"x","to":"y","role":"child","message":"fuga","status":"queued","ack_at":""}' > "$TMPD/fuera/real.jsonl"
  ln -s "$TMPD/fuera/real.jsonl" "$SAVIA_MSG_DIR/inbox/enlace.jsonl"
  run bash "$SCRIPT" list --inbox enlace
  [ "$status" -eq 2 ]
  [[ "$output" != *"fuga"* ]]
}

@test "stat cuenta inboxes y mensajes del ledger" {
  bash "$SCRIPT" send --to a --message "1" >/dev/null 2>&1
  bash "$SCRIPT" send --to b --message "2" >/dev/null 2>&1
  run bash "$SCRIPT" stat
  [ "$status" -eq 0 ]
  [[ "$output" == *"inboxes: 2"* ]]
  [[ "$output" == *"mensajes: 2"* ]]
}

@test "status --id con inyección Python no ejecuta código (aud2 P1)" {
  bash "$SCRIPT" send --to worker --message "hola" >/dev/null 2>&1
  run bash "$SCRIPT" status --id ".*' or print('INJECTED') or '\|.*"
  [[ "$output" != *"INJECTED"* ]]
}

@test "list --inbox rechaza escape de ruta y no lee inbox ajena (aud2 P1)" {
  bash "$SCRIPT" send --to worker-b --message "secreto-b" >/dev/null 2>&1
  run bash "$SCRIPT" list --inbox ../inbox/worker-b
  [ "$status" -ne 0 ]
  [[ "$output" != *"secreto-b"* ]]
}

@test "list marca el remitente como no verificado (aud2 P1)" {
  bash "$SCRIPT" send --to worker --role steer --from savia --message "cambia de encargo" >/dev/null 2>&1
  run bash "$SCRIPT" list --inbox worker
  [ "$status" -eq 0 ]
  [[ "$output" == *"no verificado"* ]]
}

@test "la skill declara que ningún mensaje concede autoridad (aud2 P1)" {
  grep -qi "no concede" .claude/skills/agent-messaging/SKILL.md
  grep -qi "no autentica" .claude/skills/agent-messaging/SKILL.md
}

# ── Enlaces simbólicos en la escritura (auditoría 2026-12-23) ────────────────

enlazar_fuera() { # nombre → bandeja enlazada a un fichero externo
  mkdir -p "$TMPD/fuera" "$SAVIA_MSG_DIR/inbox"
  printf '%s\n' '{"id":"m-ext","from":"x","to":"y","role":"child","message":"ajeno","status":"queued","ack_at":""}' > "$TMPD/fuera/$1.jsonl"
  cp "$TMPD/fuera/$1.jsonl" "$TMPD/original.jsonl"
  ln -s "$TMPD/fuera/$1.jsonl" "$SAVIA_MSG_DIR/inbox/$1.jsonl"
}

@test "send a una bandeja enlazada fuera se rechaza sin escribir nada" {
  enlazar_fuera victima
  run bash "$SCRIPT" send --to victima --message "desvio"
  [ "$status" -ne 0 ]
  cmp "$TMPD/fuera/victima.jsonl" "$TMPD/original.jsonl"
  [ ! -e "$SAVIA_MSG_DIR/ledger.jsonl" ]
}

@test "broadcast omite las bandejas enlazadas y entrega al resto" {
  bash "$SCRIPT" send --to a --message "init" >/dev/null 2>&1
  enlazar_fuera victima
  run bash "$SCRIPT" send --to all --broadcast --message "parad"
  [ "$status" -eq 0 ]
  grep -q '"message":"parad"' "$SAVIA_MSG_DIR/inbox/a.jsonl"
  cmp "$TMPD/fuera/victima.jsonl" "$TMPD/original.jsonl"
}

@test "ack no reescribe una bandeja enlazada fuera" {
  enlazar_fuera victima
  run bash "$SCRIPT" ack --id m-ext
  [ "$status" -ne 0 ]
  cmp "$TMPD/fuera/victima.jsonl" "$TMPD/original.jsonl"
}

@test "ledger enlazado fuera: send y ack fallan sin tocar el destino" {
  mkdir -p "$SAVIA_MSG_DIR"
  printf 'intacto\n' > "$TMPD/ajeno.txt"
  ln -s "$TMPD/ajeno.txt" "$SAVIA_MSG_DIR/ledger.jsonl"
  run bash "$SCRIPT" send --to worker --message "x"
  [ "$status" -ne 0 ]
  run bash "$SCRIPT" ack --id m-ext
  [ "$status" -ne 0 ]
  [ "$(cat "$TMPD/ajeno.txt")" = "intacto" ]
}

@test "status marca el remitente como no verificado" {
  local id; id=$(bash "$SCRIPT" send --to worker --from savia --message "x" 2>/dev/null)
  run bash "$SCRIPT" status --id "$id"
  [ "$status" -eq 0 ]
  [[ "$output" == *"from=savia(no verificado)"* ]]
}

# ── Directorio enlazado y enlaces duros (revisión 2026-12-23) ────────────────

@test "directorio de bandejas enlazado: send, broadcast y ack no escriben fuera" {
  mkdir -p "$TMPD/fuera" "$SAVIA_MSG_DIR"
  printf '%s\n' '{"id":"m-ext","from":"x","to":"y","role":"child","message":"ajeno","status":"queued","ack_at":""}' > "$TMPD/fuera/b.jsonl"
  cp "$TMPD/fuera/b.jsonl" "$TMPD/original.jsonl"
  ln -s "$TMPD/fuera" "$SAVIA_MSG_DIR/inbox"
  run bash "$SCRIPT" send --to a --message "desvio"
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/fuera/a.jsonl" ]
  run bash "$SCRIPT" send --to all --broadcast --message "desvio"
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" ack --id m-ext
  [ "$status" -eq 2 ]
  cmp "$TMPD/fuera/b.jsonl" "$TMPD/original.jsonl"
  [ ! -e "$SAVIA_MSG_DIR/ledger.jsonl" ]
}

@test "bandeja con enlace duro: send, broadcast y ack no la escriben" {
  mkdir -p "$TMPD/fuera" "$SAVIA_MSG_DIR/inbox"
  printf '%s\n' '{"id":"m-ext","from":"x","to":"y","role":"child","message":"ajeno","status":"queued","ack_at":""}' > "$TMPD/fuera/real.jsonl"
  cp "$TMPD/fuera/real.jsonl" "$TMPD/original.jsonl"
  ln "$TMPD/fuera/real.jsonl" "$SAVIA_MSG_DIR/inbox/duro.jsonl"
  run bash "$SCRIPT" send --to duro --message "desvio"
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" send --to all --broadcast --message "desvio"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" ack --id m-ext
  [ "$status" -ne 0 ]
  cmp "$TMPD/fuera/real.jsonl" "$TMPD/original.jsonl"
}

@test "ledger con enlace duro: send y ack fallan sin tocar el destino" {
  mkdir -p "$SAVIA_MSG_DIR"
  printf '{"id":"m-ext","status":"queued"}\n' > "$TMPD/ajeno.jsonl"
  cp "$TMPD/ajeno.jsonl" "$TMPD/original.jsonl"
  ln "$TMPD/ajeno.jsonl" "$SAVIA_MSG_DIR/ledger.jsonl"
  run bash "$SCRIPT" send --to worker --message "x"
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" ack --id m-ext
  [ "$status" -eq 2 ]
  cmp "$TMPD/ajeno.jsonl" "$TMPD/original.jsonl"
}

@test "ack con ledger inválido falla sin marcar leída la bandeja (sin escritura a medias)" {
  local id; id=$(bash "$SCRIPT" send --to worker --message "x" 2>/dev/null)
  cp "$SAVIA_MSG_DIR/inbox/worker.jsonl" "$TMPD/bandeja.jsonl"
  mv "$SAVIA_MSG_DIR/ledger.jsonl" "$TMPD/ajeno.jsonl"
  ln -s "$TMPD/ajeno.jsonl" "$SAVIA_MSG_DIR/ledger.jsonl"
  run bash "$SCRIPT" ack --id "$id"
  [ "$status" -eq 2 ]
  cmp "$SAVIA_MSG_DIR/inbox/worker.jsonl" "$TMPD/bandeja.jsonl"
}
