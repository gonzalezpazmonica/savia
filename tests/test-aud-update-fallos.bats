#!/usr/bin/env bats
# Auditoría 2026-12-23 (instaladores de actualización): un fallo no se da por éxito.
#  1. El pre-commit instalado por install-git-hooks.sh deja pasar el commit si la
#     primera revisión falla o si el gate de secretos pide bloquear.
#  2. opencode-install.sh reemplaza opencode.json y borra la configuración local.
#  3. savia-install.sh dice «completado» aunque haya pasos fallidos.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  W="$BATS_TEST_TMPDIR"
}

# ── pre-commit ──────────────────────────────────────────────────────────────
# hook_repo: repo temporal con el hook instalado y las dos revisiones sustituidas.
hook_repo() {
  L="$W/repo"
  git init -q -b agent/x "$L"
  mkdir -p "$L/scripts" "$L/.claude/hooks"
  cp "$REPO/scripts/install-git-hooks.sh" "$L/scripts/"
  stub pre-commit-review 'exit 0'
  stub stop-quality-gate 'exit 0'
  bash "$L/scripts/install-git-hooks.sh" >/dev/null
  cd "$L"
}
stub() {
  printf '#!/bin/bash\n%s\n' "$2" > "$W/repo/.claude/hooks/$1.sh"
  chmod +x "$W/repo/.claude/hooks/$1.sh"
}

@test "pre-commit: con las dos revisiones correctas deja pasar" {
  hook_repo
  run .git/hooks/pre-commit
  [ "$status" -eq 0 ]
}

@test "pre-commit: un fallo de la primera revisión bloquea" {
  hook_repo
  stub pre-commit-review 'exit 3'
  run .git/hooks/pre-commit
  [ "$status" -ne 0 ]
}

@test "pre-commit: un fallo de la segunda revisión bloquea" {
  hook_repo
  stub stop-quality-gate 'exit 3'
  run .git/hooks/pre-commit
  [ "$status" -ne 0 ]
}

@test "pre-commit: la decisión block del gate de secretos bloquea y muestra el motivo" {
  hook_repo
  stub stop-quality-gate 'jq -n "{decision: \"block\", reason: \"motivo-de-prueba\"}"; exit 0'
  run .git/hooks/pre-commit
  [ "$status" -ne 0 ]
  [[ "$output" == *"motivo-de-prueba"* ]]
}

# ── opencode-install ────────────────────────────────────────────────────────
oc() { SAVIA_HOME="$W/h" bash "$REPO/scripts/opencode-install.sh" --link-only "$@"; }
# q <filtro jq>: aserto sobre la configuración escrita.
q() { jq -e "$1" "$W/h/opencode/opencode.json" >/dev/null; }

@test "opencode: reinstalar conserva las claves y plugins locales" {
  mkdir -p "$W/h/opencode"
  echo '{"model":"local/x","plugins":["otro-plugin"]}' > "$W/h/opencode/opencode.json"
  run oc --flavor v2
  [ "$status" -eq 0 ]
  q '.model == "local/x"'
  q '.plugins[0] == "otro-plugin"'
  q '.plugins | length == 2'
  run oc --flavor v2
  [ "$status" -eq 0 ]
  q '.plugins | length == 2'
}

@test "opencode: cambiar de sabor mueve solo la entrada propia" {
  mkdir -p "$W/h/opencode"
  echo '{"model":"local/x"}' > "$W/h/opencode/opencode.json"
  oc --flavor v2 >/dev/null
  run oc --flavor v1
  [ "$status" -eq 0 ]
  q '.model == "local/x"'
  q 'has("plugins") | not'
  q '.plugin | length == 1'
}

@test "opencode: una configuración que no se puede leer no se toca y el comando falla" {
  mkdir -p "$W/h/opencode"
  printf '{ // comentario\n "model": "local/x" }\n' > "$W/h/opencode/opencode.json"
  cp "$W/h/opencode/opencode.json" "$W/antes"
  run oc --flavor v2
  [ "$status" -eq 3 ]
  cmp "$W/antes" "$W/h/opencode/opencode.json"
  [ "$(ls -A "$W/h/opencode" | grep -c 'opencode.json')" -eq 1 ]
}

# ── savia-install ───────────────────────────────────────────────────────────
# install_with <rc>: PROJECT_ROOT con todos los guiones de paso; opencode-install
# sale con <rc> y el resto con 0. SIN=<guion> no crea ese guion.
# paso_stub <guion> <rc>
paso_stub() {
  [[ "${SIN:-}" == "$1" ]] && return 0
  printf '#!/usr/bin/env bash\nexit %s\n' "$2" > "$W/root/scripts/$1.sh"
}
install_with() {
  local root="$W/root"
  mkdir -p "$root/scripts" "$W/home" "$W/bin"
  cp "$REPO/scripts/savia-install.sh" "$root/scripts/"
  local s
  for s in install-memory-deps savia-automations setup-merge-drivers savia-memory-bootstrap; do
    paso_stub "$s" 0
  done
  paso_stub opencode-install "$1"
  printf '#!/usr/bin/env bash\necho "$2 $3" >> "%s/log"\n' "$W" > "$root/scripts/savia-bootstrap-log.sh"
  printf '#!/usr/bin/env bash\n[[ "${1:-}" == -l ]] && exit 1\ncat >/dev/null; exit %s\n' "${CRON_RC:-0}" > "$W/bin/crontab"
  printf '#!/usr/bin/env bash\necho v22.0.0\n' > "$W/bin/node"
  chmod +x "$root/scripts/"*.sh "$W/bin/crontab" "$W/bin/node"
  cd "$W"
  HOME="$W/home" PATH="$W/bin:$PATH" PROJECT_ROOT="$root" bash "$root/scripts/savia-install.sh"
}

@test "savia-install: sin fallos dice completado y registra done 0" {
  run install_with 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"Savia install completado."* ]]
  grep -qx "savia-install 0" <(tail -1 "$W/log")
}

@test "savia-install: un paso fallido se nombra al final y done no es 0" {
  run install_with 1
  [ "$status" -eq 1 ]
  [[ "$output" != *"Savia install completado."* ]]
  [[ "$output" == *"incompleto"*"opencode-link"* ]]
  grep -qx "savia-install 1" <(tail -1 "$W/log")
}

@test "savia-install: un crontab que rechaza la entrada no se da por instalado" {
  CRON_RC=1 run install_with 0
  [ "$status" -eq 1 ]
  [[ "$output" == *"incompleto"*"automations-cron"* ]]
  grep -qx "automations-cron 1" "$W/log"
}

# ausente_falla <guion> <paso>: sin ese guion el instalador no se da por completado.
ausente_falla() {
  SIN="$1" run install_with 0
  [ "$status" -eq 1 ]
  [[ "$output" != *"Savia install completado."* ]]
  [[ "$output" == *"incompleto"*"$2"* ]]
  grep -qx "savia-install 1" <(tail -1 "$W/log")
}

@test "savia-install: sin savia-automations no se da por completado" {
  ausente_falla savia-automations automations
}

@test "savia-install: sin opencode-install no se da por completado" {
  ausente_falla opencode-install opencode
}

@test "savia-install: sin setup-merge-drivers no se da por completado" {
  ausente_falla setup-merge-drivers merge-drivers
}

@test "savia-install: sin savia-memory-bootstrap no se da por completado" {
  ausente_falla savia-memory-bootstrap memory-bootstrap
}

@test "savia-install: sin las deps opcionales de memoria completa y las nombra" {
  SIN=install-memory-deps run install_with 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"Savia install completado."*"opcionales omitidos: memory-deps"* ]]
  grep -qx "savia-install 0" <(tail -1 "$W/log")
}

@test "savia-install: sin crontab completa y lo nombra como omitido" {
  printf 'command() { [[ "${2:-}" == crontab ]] && return 1; builtin command "$@"; }\n' > "$W/sin-crontab"
  BASH_ENV="$W/sin-crontab" run install_with 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"Savia install completado."*"opcionales omitidos: automations-cron"* ]]
}
