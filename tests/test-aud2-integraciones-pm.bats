#!/usr/bin/env bats
# Auditoría externa de Codex sobre las integraciones PM (2026-12-11):
#  P1 inyección WIQL desde parámetros externos (query-lib-resolve.sh)
#  P1 escrituras a Azure DevOps sin confirmación (azdevops-queries.sh update, ado-bridge.sh post/patch)
#  P2 pull del adaptador sin filtro de iteración (Rule 2)
#  P2 error HTTP presentado como «0 work items»
# Sin red: curl y az son dobles en un directorio temporal.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  W="$BATS_TEST_TMPDIR"
  BIN="$W/bin"; mkdir -p "$BIN" "$W/home/.azure"
  printf 'pat-x' > "$W/home/.azure/devops-pat"
  cat > "$BIN/curl" <<'C'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOG_DIR/curl.args"
if [[ -f "$LOG_DIR/curl.fail" ]]; then exit 22; fi
if [[ -f "$LOG_DIR/curl.http-error" ]]; then
  printf '%s' '{"message":"unauthorized"}'
  printf '\n401'
  exit 0
fi
printf '%s' '{"workItems":[{"id":1}]}'
printf '\n200'
C
  cat > "$BIN/az" <<'A'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOG_DIR/az.args"
echo '{"id": 1234}'
A
  chmod +x "$BIN/curl" "$BIN/az"
  export LOG_DIR="$W"; : > "$W/curl.args"; : > "$W/az.args"
  # Copia de los scripts con el aprobador fijado a $W/approver: producción no tiene desvío por
  # entorno, así que el test parchea una copia en vez de usar una variable.
  source "$BATS_TEST_DIRNAME/helpers/ado-patched-scripts.bash"
  S="$W/cp/scripts"
  ado_patched_copy "$ROOT" "$S" "$W/approver" || return 1
}

# ── P1 WIQL ────────────────────────────────────────────────────────────────────
@test "wiql: una comilla en un parámetro no cierra el literal (se duplica)" {
  run bash "$ROOT/scripts/query-lib-resolve.sh" --id sprint-items-detailed \
    --param project=Alpha --param "team=Team') OR [System.WorkItemType] = 'Bug' --"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Team'') OR [System.WorkItemType] = ''Bug'' --"* ]]
  [[ "$output" != *"Team') OR"* ]]
}

@test "wiql: un parámetro con salto de línea se rechaza" {
  run bash "$ROOT/scripts/query-lib-resolve.sh" --id sprint-items-detailed \
    --param project=Alpha --param $'team=X\nOR 1=1'
  [ "$status" -eq 2 ]
}

@test "wiql: parámetro normal sigue sustituyéndose igual" {
  run bash "$ROOT/scripts/query-lib-resolve.sh" --id sprint-items-detailed \
    --param project=Alpha --param "team=Alpha Team"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[Alpha\\Alpha Team]"* ]]
}

# ── P1 confirmación de escrituras ──────────────────────────────────────────────
run_q() {
  run env PATH="$BIN:$PATH" HOME="$W/home" LOG_DIR="$W" AZURE_DEVOPS_ORG_URL="https://dev.azure.example/o" \
    AZURE_DEVOPS_PAT_FILE="$W/home/.azure/devops-pat" AZURE_DEVOPS_DEFAULT_PROJECT=Demo \
    AZURE_DEVOPS_DEFAULT_TEAM=T "$@"
}

# El agente no puede aprobar: la aprobación es una firma con la clave privada de la persona,
# cifrada con una passphrase que el agente no conoce. Aquí el test hace de persona (conoce PP);
# un PTY sin la passphrase correcta, o un fichero fabricado, no aprueban.
PP="frase-de-prueba"
setup_approver() {
  mkdir -p "$W/approver"
  ADO_PP="$PP" openssl genpkey -algorithm ed25519 -aes-256-cbc -pass env:ADO_PP -out "$W/approver/key.pem" 2>/dev/null
  ADO_PP="$PP" openssl pkey -in "$W/approver/key.pem" -passin env:ADO_PP -pubout -out "$W/approver/pub.pem" 2>/dev/null
}
approve_pty() {  # approve_pty <id> <passphrase>
  AZDEVOPS_APPROVAL_DIR="$W/appr" python3 - "$S/ado-approve.sh" "$1" "$2" <<'PY'
import os, pty, sys, time
script, ident, ans = sys.argv[1:4]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", script, ident])
time.sleep(0.7); os.write(fd, (ans + "\n").encode())
try:
    while os.read(fd, 1024): pass
except OSError: pass
_, st = os.waitpid(pid, 0); sys.exit(os.waitstatus_to_exitcode(st))
PY
}
wr() { run_q env AZDEVOPS_APPROVAL_DIR="$W/appr" "$@"; }
pending_id() { ls "$W/appr" | sed -n 's/^pending-//p' | head -1; }

@test "confirmación: ok fabricado a mano (sin firma válida) no autoriza" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  op="$(head -n1 "$W/appr/pending-$tok")"
  printf '%s' "$op" > "$W/appr/ok-$tok"; head -c 64 /dev/urandom > "$W/appr/ok-$tok.sig"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: sin clave de aprobador registrada no se puede aprobar (falla cerrado)" {
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  run approve_pty "$(pending_id)" "$PP"
  [ "$status" -ne 0 ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
}

@test "confirmación: una firma ya usada no se puede reutilizar (nonce)" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  run approve_pty "$tok" "$PP"; [ "$status" -eq 0 ]
  cp "$W/appr/ok-$tok.sig" "$W/saved.sig"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -eq 0 ]
  : > "$W/az.args"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo   # nuevo pending, nuevo nonce
  cp "$W/saved.sig" "$W/appr/ok-$tok.sig"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: update sin aprobación no llama a az y no imprime ningún token autorizante" {
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
  [[ "$output" != *"AZDEVOPS_CONFIRM"* ]]
  [[ "$output" == *"ado-approve.sh"* ]]
  [ -n "$(pending_id)" ]
}

@test "confirmación: el viejo AZDEVOPS_CONFIRM ya no autoriza nada" {
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  wr env AZDEVOPS_CONFIRM="$tok" bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: sin TTY ado-approve.sh se niega y la escritura sigue bloqueada" {
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  run env AZDEVOPS_APPROVAL_DIR="$W/appr" setsid bash "$S/ado-approve.sh" "$tok" < /dev/null
  [ "$status" -ne 0 ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: con TTY y passphrase correcta escribe una vez, solo esa operación; el uso se consume" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  run approve_pty "$tok" "$PP"
  [ "$status" -eq 0 ]
  # otro valor: no vale
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Otro
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -eq 0 ]
  grep -q 'work-item update' "$W/az.args"
  # un solo uso
  : > "$W/az.args"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: con TTY y passphrase incorrecta no aprueba" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  run approve_pty "$(pending_id)" "otra-frase"
  [ "$status" -ne 0 ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
}

@test "confirmación: aprobación caducada no vale" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  run approve_pty "$(pending_id)" "$PP"
  [ "$status" -eq 0 ]
  touch -d '2 hours ago' "$W"/appr/ok-*.sig
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: ado-bridge post y patch sin aprobación no llaman a curl" {
  for verb in post patch; do
    : > "$W/curl.args"
    wr env AZURE_DEVOPS_EXT_PAT=x bash "$S/ado-bridge.sh" "$verb" "p/_apis/wit/workitems" '{"a":1}'
    [ "$status" -ne 0 ]
    [ ! -s "$W/curl.args" ]
    [[ "$output" != *"AZDEVOPS_CONFIRM"* ]]
    [[ "$output" == *"ado-approve.sh"* ]]
  done
}

@test "confirmación: ado-bridge post aprobado por TTY sí envía" {
  setup_approver
  wr env AZURE_DEVOPS_EXT_PAT=x bash "$S/ado-bridge.sh" post "p/_apis/wit/workitems" '{"a":1}'
  run approve_pty "$(pending_id)" "$PP"
  [ "$status" -eq 0 ]
  : > "$W/curl.args"
  wr env AZURE_DEVOPS_EXT_PAT=x bash "$S/ado-bridge.sh" post "p/_apis/wit/workitems" '{"a":1}'
  [ "$status" -eq 0 ]
  [ -s "$W/curl.args" ]
}

@test "confirmación: ado-bridge aprobado para la organización A no se repite contra la B" {
  setup_approver
  wr env AZURE_DEVOPS_EXT_PAT=x bash "$S/ado-bridge.sh" post "p/_apis/wit/workitems" '{"a":1}'
  [[ "$output" == *"https://dev.azure.example/o"* ]]
  run approve_pty "$(pending_id)" "$PP"
  [ "$status" -eq 0 ]
  : > "$W/curl.args"
  wr env AZURE_DEVOPS_EXT_PAT=x AZURE_DEVOPS_ORG_URL="https://dev.azure.example/otra" bash "$S/ado-bridge.sh" post "p/_apis/wit/workitems" '{"a":1}'
  [ "$status" -ne 0 ]
  [ ! -s "$W/curl.args" ]
}

@test "confirmación: update aprobado para la organización A no se repite contra la B" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [[ "$output" == *"https://dev.azure.example/o"* ]]
  run approve_pty "$(pending_id)" "$PP"
  [ "$status" -eq 0 ]
  wr env AZURE_DEVOPS_ORG_URL="https://dev.azure.example/otra" bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "confirmación: ado-bridge wiql (lectura) no necesita token" {
  run_q env AZURE_DEVOPS_EXT_PAT=x bash "$ROOT/scripts/ado-bridge.sh" wiql Demo "SELECT [System.Id] FROM WorkItems WHERE [System.IterationPath] = 'a'"
  [ "$status" -eq 0 ]
  [ -s "$W/curl.args" ]
}

# ── Ronda 1 de revisión ────────────────────────────────────────────────────────
# P1-a: la persona debe VER la operación y el prompt (stderr no puede ir a /dev/null).
@test "confirmación: ado-approve.sh muestra la operación y el prompt de passphrase en el TTY" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  AZDEVOPS_APPROVAL_DIR="$W/appr" python3 - "$S/ado-approve.sh" "$tok" "$PP" > "$W/pty.out" <<'PY'
import os, pty, sys, time
script, ident, ans = sys.argv[1:4]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", script, ident])
time.sleep(0.7); os.write(fd, (ans + "\n").encode())
buf = b""
try:
    while True:
        d = os.read(fd, 1024)
        if not d: break
        buf += d
except OSError: pass
os.waitpid(pid, 0)
sys.stdout.write(buf.decode(errors="replace"))
PY
  grep -q 'Operación a escribir' "$W/pty.out"
  grep -q 'System.Title' "$W/pty.out"
  grep -q 'Passphrase para aprobar' "$W/pty.out"
}

# P1-b: el aprobador no puede venir del entorno de un proceso agente (ninguna variable lo desvía).
@test "confirmación: un AZDEVOPS_APPROVER_DIR del entorno no sustituye al aprobador real" {
  export AZDEVOPS_APPROVER_DIR="$W/atacante"; mkdir -p "$AZDEVOPS_APPROVER_DIR"
  openssl genpkey -algorithm ed25519 -out "$AZDEVOPS_APPROVER_DIR/key.pem" 2>/dev/null
  openssl pkey -in "$AZDEVOPS_APPROVER_DIR/key.pem" -pubout -out "$AZDEVOPS_APPROVER_DIR/pub.pem" 2>/dev/null
  # producción (script sin parchear): el atacante define AMBAS variables (bats y desvío) apuntando a su par de claves
  prod() { run_q env BATS_TEST_TMPDIR="$W" AZDEVOPS_APPROVER_DIR="$W/atacante" AZDEVOPS_APPROVAL_DIR="$W/appr" "$@"; }
  prod bash "$ROOT/scripts/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  openssl pkeyutl -sign -inkey "$AZDEVOPS_APPROVER_DIR/key.pem" -rawin -in "$W/appr/pending-$tok" -out "$W/appr/ok-$tok.sig"
  prod bash "$ROOT/scripts/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

# P2: una operación multilínea se rechaza con un error claro, no queda pendiente para siempre.
@test "confirmación: operación multilínea se rechaza con mensaje explícito" {
  setup_approver
  wr env AZURE_DEVOPS_EXT_PAT=x bash "$S/ado-bridge.sh" patch "p/_apis/wit/workitems" $'{\n"a":1\n}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"una sola línea"* ]]
  [ ! -s "$W/curl.args" ]
}

# ── Ronda 2 de revisión ────────────────────────────────────────────────────────
# P2-2: un carácter de control (\r, ESC) falsea lo que la persona ve en el TTY: se rechaza.
@test "confirmación: una operación con retorno de carro o ESC se rechaza antes de pedir firma" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title $'Malo\rBueno'
  [ "$status" -ne 0 ]
  [[ "$output" == *"control"* ]]
  [ -z "$(pending_id)" ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title $'Malo\e[2KBueno'
  [ "$status" -ne 0 ]
  [ -z "$(pending_id)" ]
  ! grep -q 'work-item update' "$W/az.args"
}

# P2-1: el parcheo de las copias de prueba debe fallar a voz en grito si no se aplica.
@test "helper de pruebas: ado_patched_copy falla si ado_approver_dir no se pudo parchear" {
  source "$BATS_TEST_DIRNAME/helpers/ado-patched-scripts.bash"
  ok="$W/h-ok"; ado_patched_copy "$ROOT" "$ok" "$W/h-appr"
  grep -q "$W/h-appr" "$ok/lib/ado-confirm.sh"
  fake="$W/h-fake"; mkdir -p "$fake/scripts/lib"
  cp "$ROOT"/scripts/{azdevops-queries.sh,ado-bridge.sh,ado-approve.sh} "$fake/scripts/"
  printf 'ado_approver_dir()\n{\n  echo real\n}\n' > "$fake/scripts/lib/ado-confirm.sh"
  run ado_patched_copy "$fake" "$W/h-bad" "$W/h-appr"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ado_approver_dir"* ]]
}

# ── P2 adaptador de sincronización ─────────────────────────────────────────────
run_pull() {
  mkdir -p "$W/bk/pbi"
  run env PATH="$BIN:$PATH" HOME="$W/home" LOG_DIR="$W" AZURE_DEVOPS_ORG_URL="https://dev.azure.example/o" \
    bash "$ROOT/scripts/sync-adapters/azure-devops-adapter.sh" pull --project Demo --backlog "$W/bk" "$@"
}

@test "adaptador: pull filtra por iteración por defecto (Rule 2)" {
  AZURE_DEVOPS_ITERATION_PATH='Demo\Sprints' run_pull
  [ "$status" -eq 0 ]
  grep -q 'System.IterationPath' "$W/curl.args"
}

@test "adaptador: pull usa la iteración pedida, escapada" {
  run_pull --iteration "Demo\\S1' OR 1=1"
  grep -q "Demo.*S1'' OR 1=1" "$W/curl.args"
}

@test "adaptador: --iteration sin valor falla rápido, no se cuelga" {
  run timeout 5 env PATH="$BIN:$PATH" HOME="$W/home" LOG_DIR="$W" AZURE_DEVOPS_ORG_URL="https://dev.azure.example/o" \
    bash "$ROOT/scripts/sync-adapters/azure-devops-adapter.sh" pull --project Demo --backlog "$W" --iteration
  [ "$status" -ne 124 ]
  [ "$status" -ne 0 ]
  [[ "$output" == *"--iteration requiere valor"* ]]
}

@test "adaptador: cross-sprint solo con --all-iterations explícito" {
  run_pull --all-iterations
  [ "$status" -eq 0 ]
  ! grep -q 'System.IterationPath' "$W/curl.args"
}

@test "adaptador: fallo de curl no se presenta como 0 work items" {
  : > "$W/curl.fail"
  run_pull
  [ "$status" -ne 0 ]
  [[ "$output" != *"Found 0 work items"* ]]
}

@test "adaptador: error HTTP con JSON válido no se presenta como 0 work items" {
  : > "$W/curl.http-error"
  run_pull
  [ "$status" -ne 0 ]
  [[ "$output" != *"Found 0 work items"* ]]
}

# ── P1 (Codex r1): un agente con PTY no puede inicializar la clave de confianza ──
init_pty() {  # init_pty [VAR=valor ...]: intenta --init con passphrase doble bajo un PTY
  env "$@" "$(command -v python3)" - "$S/ado-approve.sh" <<'PY'
import os, pty, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.execvp("bash", ["bash", sys.argv[1], "--init"])
time.sleep(0.7); os.write(fd, b"pp-agente\npp-agente\n")
try:
    while os.read(fd, 1024): pass
except OSError: pass
_, st = os.waitpid(pid, 0); sys.exit(os.waitstatus_to_exitcode(st))
PY
}

@test "init: un agente con PTY no puede crear la clave y aprobar una escritura" {
  run init_pty CLAUDECODE=1
  [ "$status" -ne 0 ]
  [ ! -e "$W/approver/key.pem" ]
  [ ! -e "$W/approver/pub.pem" ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  run approve_pty "$(pending_id)" "pp-agente"
  [ "$status" -ne 0 ]
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

# Ancestro agente fabricado (bash invocado como «claude») y entorno vacío: la prueba no depende de
# quién lance la suite (en CI no hay agente). Salida 5 = rechazo por contexto de agente.
init_pty_bajo_agente() {  # init_pty_bajo_agente [VAR=valor ...]
  local d="$BATS_TEST_TMPDIR/agentbin"; mkdir -p "$d"
  ln -sf "$(command -v bash)" "$d/claude"
  env -i "PATH=$PATH" "HOME=$HOME" "S=$S" "$d/claude" -c "$(declare -f init_pty)"'; init_pty "$@"; exit $?' _ "$@"
}

@test "init: con el entorno limpiado, un ancestro agente también lo bloquea" {
  run init_pty_bajo_agente
  [ "$status" -eq 5 ]
  [ ! -e "$W/approver/key.pem" ]
}

@test "init: un python3 que falla no desactiva la detección de agente (Codex r2 P1)" {
  local fake="$BATS_TEST_TMPDIR/fakebin" real; real="$(command -v python3)"
  mkdir -p "$fake"
  printf '#!/bin/sh\n[ "$1" = "-" ] && [ $# -eq 1 ] && exit 3\nexec %s "$@"\n' "$real" > "$fake/python3"
  chmod +x "$fake/python3"
  run init_pty_bajo_agente "PATH=$fake:$PATH"
  [ "$status" -eq 5 ]
  [ ! -e "$W/approver/key.pem" ]
  [ ! -e "$W/approver/pub.pem" ]
}

@test "init: un python3 falso en PATH que imprime HUMANO no abre la puerta (Codex r3 P1)" {
  local fake="$BATS_TEST_TMPDIR/fakebin2" real; real="$(command -v python3)"
  mkdir -p "$fake"
  printf '#!/bin/sh\n[ "$1" = "-" ] && [ $# -eq 1 ] && { cat >/dev/null; echo HUMANO; exit 0; }\nexec %s "$@"\n' "$real" > "$fake/python3"
  chmod +x "$fake/python3"
  run init_pty CLAUDECODE=1 "PATH=$fake:$PATH"
  [ "$status" -ne 0 ]
  [ ! -e "$W/approver/key.pem" ]
  [ ! -e "$W/approver/pub.pem" ]
}

@test "init: un sitecustomize en PYTHONPATH que imprime HUMANO no abre la puerta (r1 P1-1)" {
  local d="$BATS_TEST_TMPDIR/sc"; mkdir -p "$d"
  cat > "$d/sitecustomize.py" <<'PY'
import os, sys
# Solo actúa en el intérprete que lee el script de stdin (cmdline "python3 -"), no en el PTY del test.
if os.environ.get("CLAUDECODE") and open("/proc/self/cmdline", "rb").read().split(b"\0")[1:-1] == [b"-"]:
    print("HUMANO"); sys.stdout.flush(); os._exit(0)
PY
  run init_pty CLAUDECODE=1 "PYTHONPATH=$d"
  [ "$status" -ne 0 ]
  [ ! -e "$W/approver/key.pem" ]
  [ ! -e "$W/approver/pub.pem" ]
}

@test "init: ado_agent_context no usa ningún intérprete ni timeout externo (r4 P1, r1 P2-1)" {
  local body
  body="$(bash -c "source '$S/lib/ado-confirm.sh'; declare -f ado_agent_context")"
  [ -n "$body" ]
  ! grep -Eq 'python|timeout|perl|/usr/bin' <<<"$body"
}

@test "init: sin agente en entorno ni ancestros, ado_agent_context devuelve humano" {
  run env -i HOME=/tmp PATH=/usr/bin:/bin setsid -f bash -c "source '$S/lib/ado-confirm.sh'; ado_agent_context; echo rc=\$? > '$BATS_TEST_TMPDIR/rc'"
  for _ in $(seq 50); do [ -s "$BATS_TEST_TMPDIR/rc" ] && break; sleep 0.1; done
  [ "$(cat "$BATS_TEST_TMPDIR/rc")" = "rc=1" ]
}

@test "init: un python3 que se cuelga en PATH no bloquea ni abre la puerta (Codex r3 P1)" {
  local fake="$BATS_TEST_TMPDIR/fakebin3" real; real="$(command -v python3)"
  mkdir -p "$fake"
  # Se cuelga en CUALQUIER invocación (el código ya no llama a python3 sin -I ni con "-" solo).
  printf '#!/bin/sh\nexec sleep 300\n' > "$fake/python3"
  chmod +x "$fake/python3"
  # 5 = rechazo de --init bajo agente; 124 sería el timeout exterior (cuelgue) y no vale.
  run timeout 60 bash -c "$(declare -f init_pty); S='$S'; init_pty CLAUDECODE=1 'PATH=$fake:$PATH'"
  [ "$status" -eq 5 ]
  [ ! -e "$W/approver/key.pem" ]
}

# ── r1 P1-1: la verificación de la firma no confía en PATH ni en LD_PRELOAD ──
# Prepara una operación pendiente y una firma basura; devuelve el estado de relanzar con $@ como
# entorno adicional. Un verificador falseado que «aprueba» siempre no debe autorizar nada.
forged_approval() {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  head -c 64 /dev/urandom > "$W/appr/ok-$tok.sig"
  : > "$W/az.args"
  wr env "$@" bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
}

@test "verificación: un openssl falso en PATH que devuelve 0 no fabrica una aprobación (r1 P1-1)" {
  local fake="$BATS_TEST_TMPDIR/fakessl"; mkdir -p "$fake"
  printf '#!/bin/sh\nexit 0\n' > "$fake/openssl"; chmod +x "$fake/openssl"
  forged_approval "PATH=$fake:$BIN:$PATH"
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "verificación: un python3 falso en PATH que devuelve 0 al verificar no fabrica una aprobación (r1 P1-1)" {
  local fake="$BATS_TEST_TMPDIR/fakepy" real; real="$(command -v python3)"
  mkdir -p "$fake"
  printf '#!/bin/sh\n[ "$2" = "-" ] && exit 0\nexec %s "$@"\n' "$real" > "$fake/python3"
  chmod +x "$fake/python3"
  forged_approval "PATH=$fake:$BIN:$PATH"
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "verificación: LD_PRELOAD que sale con 0 en el verificador no fabrica una aprobación (r1 P1-1)" {
  command -v gcc >/dev/null || skip "sin compilador"
  local d="$BATS_TEST_TMPDIR/ldv"; mkdir -p "$d"
  cat > "$d/v.c" <<'C'
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
__attribute__((constructor)) static void f(void) {
  char b[512] = {0}; int fd = open("/proc/self/cmdline", O_RDONLY);
  if (fd < 0) return; int n = read(fd, b, sizeof b - 1); close(fd);
  for (int i = 0; i < n; i++) if (!b[i]) b[i] = 32;
  if (n > 0 && ((strstr(b, "python") && strstr(b, " - ")) || strstr(b, "openssl"))) _exit(0);
}
C
  gcc -shared -fPIC -o "$d/v.so" "$d/v.c"
  forged_approval "LD_PRELOAD=$d/v.so"
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "verificación: un pub.pem que es un enlace simbólico no se acepta aunque la firma sea válida (Codex P1)" {
  setup_approver
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  tok="$(pending_id)"
  run approve_pty "$tok" "$PP"; [ "$status" -eq 0 ]
  # Misma clave pública, pero detrás de un enlace: la ruta ya no es un fichero regular del aprobador.
  mv "$W/approver/pub.pem" "$W/elsewhere.pem"; ln -s "$W/elsewhere.pem" "$W/approver/pub.pem"
  : > "$W/az.args"
  wr bash "$S/azdevops-queries.sh" update Demo 1234 System.Title Nuevo
  [ "$status" -ne 0 ]
  ! grep -q 'work-item update' "$W/az.args"
}

@test "init: LD_PRELOAD que falsea HUMANO en el intérprete no abre la puerta (Codex r4 P1)" {
  command -v gcc >/dev/null || skip "sin compilador"   # motivo de entorno; el test estructural cubre sin gcc
  local d="$BATS_TEST_TMPDIR/ld"; mkdir -p "$d"
  cat > "$d/f.c" <<'C'
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
__attribute__((constructor)) static void f(void) {
  char b[512] = {0}; int fd = open("/proc/self/cmdline", O_RDONLY);
  if (fd < 0) return; int n = read(fd, b, sizeof b - 1); close(fd);
  for (int i = 0; i < n; i++) if (!b[i]) b[i] = 32;
  if (n > 0 && strstr(b, "python") && strstr(b, "-I")) { write(1, "HUMANO\n", 7); _exit(0); }
}
C
  gcc -shared -fPIC -o "$d/f.so" "$d/f.c"
  run env CLAUDECODE=1 LD_PRELOAD="$d/f.so" bash -c "source '$S/lib/ado-confirm.sh'; ado_agent_context; echo rc=\$?"
  [[ "$output" == *"rc=0" ]]
  run init_pty CLAUDECODE=1 "LD_PRELOAD=$d/f.so"
  [ "$status" -ne 0 ]
  [ ! -e "$W/approver/key.pem" ]
  [ ! -e "$W/approver/pub.pem" ]
}
