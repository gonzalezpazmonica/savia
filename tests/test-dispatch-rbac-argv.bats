#!/usr/bin/env bats
# Clase L2 (dato dentro del programa) y L10 (fallo cerrado) en dos gates de permiso:
#   scripts/subagent-dispatch-gate.sh  — decide si un modelo está permitido
#   scripts/enterprise/rbac-check.sh   — decide si una persona puede ejecutar un comando
# Ids, frontends, personas y comandos hostiles deben salir DENEGADOS, sin
# ejecutar nada (centinela ausente) y, en rbac-check, con una decisión JSON
# válida que coincide con el código de salida.

DISPATCH="scripts/subagent-dispatch-gate.sh"
RBAC="scripts/enterprise/rbac-check.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$(pwd)"
  T="$BATS_TEST_TMPDIR"
  SENT="$T/centinela"
  export HOME="$T/home"; mkdir -p "$HOME/.savia"
  printf 'provider: real\n' > "$HOME/.savia/preferences.yaml"
  # Proyecto falso: registro propio, sin otel-emit.
  export CLAUDE_PROJECT_DIR="$T/proj"
  mkdir -p "$CLAUDE_PROJECT_DIR/config" "$CLAUDE_PROJECT_DIR/tenants/acme"
  cat > "$CLAUDE_PROJECT_DIR/config/model-registry.json" <<'JSON'
{"models": ["real/model-a"], "native_aliases": {"claude-code": ["sonnet"]}}
JSON
  # opencode falso: lista un único modelo (la vía de respaldo del gate).
  mkdir -p "$T/bin"
  printf '#!/bin/sh\necho real/model-b\n' > "$T/bin/opencode"
  chmod +x "$T/bin/opencode"
  export PATH="$T/bin:$PATH"
  unset SAVIA_MODEL_HEAVY SAVIA_MODEL_MID SAVIA_MODEL_FAST
  cat > "$CLAUDE_PROJECT_DIR/tenants/acme/rbac.yaml" <<'YAML'
roles:
  dev:
    commands: ["sprint-*"]
users:
  ana:
    role: dev
YAML
}

teardown() { cd /; }

dispatch() { run bash "$REPO/$DISPATCH" --agent x --model "$1"; }

hostile_ids() {
  printf '%s\n' "x' or True or '" "'''" "\$(touch $SENT)" "'+__import__('os').system('touch $SENT')+'" ".*" "-e"
}

@test "dispatch: un id válido del registro sigue permitido" {
  dispatch real/model-a
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK: x → real/model-a"* ]]
}

@test "dispatch: un id válido de opencode sigue permitido" {
  dispatch real/model-b
  [ "$status" -eq 0 ]
}

@test "dispatch: ids hostiles salen denegados y sin centinela" {
  while IFS= read -r id; do
    dispatch "$id"
    [ "$status" -eq 1 ] || { echo "PERMITIDO: $id"; return 1; }
    [ ! -e "$SENT" ] || { echo "CENTINELA: $id"; return 1; }
  done < <(hostile_ids)
}

@test "dispatch: id con salto de línea sale denegado" {
  dispatch "$(printf 'real/model-a\nx')"
  [ "$status" -eq 1 ]
  dispatch "$(printf 'x\nreal/model-b')"
  [ "$status" -eq 1 ]
}

# Este test NO llega al programa: savia-env.sh pisa SAVIA_FRONTEND con
# savia_frontend (codex|opencode|claude|unknown). Comprueba solo que el entorno
# no abre el gate; el vector por argv lo cubre el test siguiente.
@test "dispatch: frontend hostil en el entorno no permite ni ejecuta" {
  for fe in "x', []) or True or ('" "'''" "\$(touch $SENT)" "x'+__import__('os').system('touch $SENT')+'"; do
    SAVIA_FRONTEND="$fe" run bash "$REPO/$DISPATCH" --agent x --model "nada/nada"
    [ "$status" -eq 1 ] || { echo "PERMITIDO con frontend: $fe"; return 1; }
    [ ! -e "$SENT" ] || { echo "CENTINELA con frontend: $fe"; return 1; }
  done
}

# exists_in_registry aislado del guion: aquí el frontend hostil sí llega al
# programa. En main, x', 0) or ['nada/nada'] or (' abría el gate.
@test "dispatch: exists_in_registry con frontend hostil deniega y no ejecuta" {
  fn="$(sed -n '/^exists_in_registry() {/,/^}/p' "$REPO/$DISPATCH")"
  [ -n "$fn" ]
  eval "$fn"
  REGISTRY="$CLAUDE_PROJECT_DIR/config/model-registry.json"
  SAVIA_FRONTEND=claude-code
  exists_in_registry sonnet || { echo "control: alias nativo no permitido"; return 1; }
  for fe in "x', 0) or ['nada/nada'] or ('" "x', []) or True or ('" "'''" "x'+__import__('os').system('touch $SENT')+'"; do
    SAVIA_FRONTEND="$fe"
    if exists_in_registry nada/nada; then echo "PERMITIDO con frontend: $fe"; return 1; fi
    [ ! -e "$SENT" ] || { echo "CENTINELA con frontend: $fe"; return 1; }
  done
}

@test "dispatch: ruta de registro con comilla sigue funcionando" {
  q="$T/pro'j"; mkdir -p "$q/config"
  cp "$CLAUDE_PROJECT_DIR/config/model-registry.json" "$q/config/"
  CLAUDE_PROJECT_DIR="$q" run bash "$REPO/$DISPATCH" --agent x --model real/model-a
  [ "$status" -eq 0 ]
}

@test "dispatch: registro ilegible deniega" {
  printf '{no es json' > "$CLAUDE_PROJECT_DIR/config/model-registry.json"
  dispatch real/model-a
  [ "$status" -eq 1 ]
  printf '["real/model-a"]' > "$CLAUDE_PROJECT_DIR/config/model-registry.json"
  dispatch real/model-a
  [ "$status" -eq 1 ]
}

# ---------- rbac-check ----------

rbac() { run bash "$REPO/$RBAC" --user "$1" --command "$2" --tenant "${3:-acme}"; }

# La decisión es JSON válido y allowed coincide con el código de salida.
# Cada línea lleva su propio `|| return 1`: si se llama dentro de `a || b`,
# bash suspende errexit y una comprobación suelta no cortaría la función.
assert_decision() {
  local want="$1" rc="$status" out="$output"
  printf '%s' "$out" | jq -e . >/dev/null || { echo "JSON inválido: $out"; return 1; }
  local allowed; allowed="$(printf '%s' "$out" | jq -r '.allowed')" || return 1
  if [ "$rc" -eq 0 ]; then
    [ "$allowed" = "true" ] || { echo "rc=0 con allowed=$allowed"; return 1; }
  else
    [ "$allowed" = "false" ] || { echo "rc=$rc con allowed=$allowed"; return 1; }
  fi
  [ "$rc" -eq "$want" ] || { echo "rc=$rc, se esperaba $want: $out"; return 1; }
  [ ! -e "$SENT" ] || { echo "CENTINELA"; return 1; }
}

@test "assert_decision falla dentro de || cuando el código no es el esperado" {
  status=0; output='{"allowed": true, "reason": "role-allowed"}'
  if assert_decision 1 || false; then echo "aceptó rc=0 como denegado"; return 1; fi
  status=1; output='{"allowed": true}'
  if assert_decision 1 || false; then echo "aceptó rc=1 con allowed=true"; return 1; fi
}

@test "rbac: persona válida y comando de su rol sigue permitido" {
  rbac ana sprint-status
  assert_decision 0
  [ "$(printf '%s' "$output" | jq -r .role)" = "dev" ]
  [ "$(printf '%s' "$output" | jq -r .reason)" = "role-allowed" ]
}

@test "rbac: comando fuera del rol deniega con JSON" {
  rbac ana deploy-prod
  assert_decision 1
  [ "$(printf '%s' "$output" | jq -r .reason)" = "role-denied" ]
}

@test "rbac: personas hostiles salen denegadas, JSON válido, sin centinela" {
  for u in 'x" + __import__("os").system("touch '"$SENT"'") + "' '"""' "\$(touch $SENT)" "$(printf 'ana\nx')" 'a"b\c'; do
    rbac "$u" sprint-status
    assert_decision 1 || { echo "persona: $u"; return 1; }
  done
}

@test "rbac: comando hostil fuera del rol sale denegado y vuelve intacto en el JSON" {
  for c in 'deploy-x" + __import__("os").system("touch '"$SENT"'") + "' 'a"b\c' "\$(touch $SENT)"; do
    rbac ana "$c"
    assert_decision 1 || { echo "comando: $c"; return 1; }
    [ "$(printf '%s' "$output" | jq -r .command)" = "$c" ] || return 1
    [ "$(printf '%s' "$output" | jq -r .reason)" = "role-denied" ] || return 1
  done
}

# Contrato: rbac-check decide por glob (fnmatch). Un comando con comillas que
# casa con sprint-* está permitido por el rol; lo que no puede hacer es
# ejecutar código ni salir alterado en el JSON.
@test "rbac: comando hostil que casa con el glob del rol se permite sin ejecutar nada" {
  c='sprint-x" + __import__("os").system("touch '"$SENT"'") + "'
  rbac ana "$c"
  assert_decision 0
  [ "$(printf '%s' "$output" | jq -r .command)" = "$c" ]
  [ "$(printf '%s' "$output" | jq -r .reason)" = "role-allowed" ]
}

@test "rbac: tenant con comilla doble en la ruta no ejecuta código" {
  t='ac"+__import__("os").system("touch '"$SENT"'")+"me'
  mkdir -p "$CLAUDE_PROJECT_DIR/tenants/$t"
  cp "$CLAUDE_PROJECT_DIR/tenants/acme/rbac.yaml" "$CLAUDE_PROJECT_DIR/tenants/$t/"
  rbac ana sprint-status "$t"
  assert_decision 0
  [ "$(printf '%s' "$output" | jq -r .tenant)" = "$t" ]
}

@test "rbac: sin PyYAML deniega aunque el comando aparezca en el fichero" {
  mkdir -p "$T/noyaml"
  printf 'raise ImportError("sin yaml")\n' > "$T/noyaml/yaml.py"
  # python3 envoltorio: quita -I y antepone un yaml que falla al importar.
  real="$(command -v python3)"; mkdir -p "$T/py"
  printf '#!/bin/bash\na=(); for x in "$@"; do [ "$x" = -I ] || a+=("$x"); done\nPYTHONPATH=%q exec %q "${a[@]}"\n' "$T/noyaml" "$real" > "$T/py/python3"
  chmod +x "$T/py/python3"
  PATH="$T/py:$PATH" run bash "$REPO/$RBAC" --user ana --command "sprint-*" --tenant acme
  assert_decision 1
  [ "$(printf '%s' "$output" | jq -r .reason)" = "pyyaml-unavailable" ]
}

@test "rbac: rbac.yaml ilegible deniega con JSON" {
  printf 'roles: [\n' > "$CLAUDE_PROJECT_DIR/tenants/acme/rbac.yaml"
  rbac ana sprint-status
  assert_decision 1
  printf -- '- solo\n- una lista\n' > "$CLAUDE_PROJECT_DIR/tenants/acme/rbac.yaml"
  rbac ana sprint-status
  assert_decision 1
}
