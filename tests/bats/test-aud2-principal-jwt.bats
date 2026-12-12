#!/usr/bin/env bats
# Auditoría externa (Codex, 2026-12-11) de verify-principal.sh, operator-grant.sh y jwt-mint.sh.
# Todo en un directorio temporal: ni ~/.savia ni los repos reales.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"

setup() {
  command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 CLI not installed"
  T="$(mktemp -d)"
  export HOME="$T/home"
  mkdir -p "$HOME/.savia"
}
teardown() { [[ -n "${T:-}" ]] && rm -rf "$T"; }

# Copia del script en un árbol falso para controlar .claude/settings.local.json
fake_tree() {
  mkdir -p "$T/tree/scripts" "$T/tree/.claude"
  cp "$REPO_ROOT/scripts/verify-principal.sh" "$T/tree/scripts/"
  VP="$T/tree/scripts/verify-principal.sh"
}

# ── P1 verify-principal ────────────────────────────────────────────────

@test "verify-principal: identidad 'operadora' sin sesiones registradas NO verifica" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  echo '{"session_id":"abc123"}' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -ne 0 ]
}

@test "verify-principal: sesiones registradas pero ninguna es la actual NO verifica" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/sessions/otra.session"
  echo '{"session_id":"abc123"}' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -ne 0 ]
}

@test "verify-principal: sin sesion actual identificable NO verifica" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/sessions/abc123.session"
  run bash "$VP"
  [ "$status" -ne 0 ]
}

@test "verify-principal: sesion actual registrada verifica (código 0 y señal)" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/sessions/abc123.session"
  echo '{"session_id":"abc123"}' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Principal verificado: operadora"* ]]
}

@test "verify-principal: id de sesion con ../ no escapa del directorio de sesiones" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/x.session"
  echo '{"session_id":"../x"}' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -ne 0 ]
}

# ── P1 operator-grant ──────────────────────────────────────────────────

grant_env() {
  export SAVIA_GRANTS_DIR="$T/grants"
  export SAVIA_ACTIVE_USER_FILE="$T/active-user.md"   # no existe: sin identidad activa
}

@test "operator-grant: --grantor sin identidad activa no emite grant" {
  grant_env
  run bash "$REPO_ROOT/scripts/operator-grant.sh" grant --scope autonomy:adversarial-security \
    --grantor operadora --context x --ttl-hours 1
  [ "$status" -ne 0 ]
  [ -z "$(ls "$SAVIA_GRANTS_DIR" 2>/dev/null)" ]
  run bash "$REPO_ROOT/scripts/operator-grant.sh" check --scope autonomy:adversarial-security
  [ "$status" -ne 0 ]
}

@test "operator-grant: check rechaza un grant con grantor ajeno sin identidad activa" {
  grant_env
  mkdir -p "$SAVIA_GRANTS_DIR"
  printf '{"scope":"autonomy:adversarial-security","grantor":"operadora","expires_epoch":%s}\n' \
    "$(( $(date +%s) + 3600 ))" > "$SAVIA_GRANTS_DIR/autonomy:adversarial-security.json"
  run bash "$REPO_ROOT/scripts/operator-grant.sh" check --scope autonomy:adversarial-security
  [ "$status" -ne 0 ]
}

@test "operator-grant: --grantor distinto de la identidad activa se rechaza" {
  grant_env
  printf 'active_slug: "monica"\n' > "$SAVIA_ACTIVE_USER_FILE"
  run bash "$REPO_ROOT/scripts/operator-grant.sh" grant --scope autonomy:adversarial-security \
    --grantor otra --context x --ttl-hours 1
  [ "$status" -ne 0 ]
  [ -z "$(ls "$SAVIA_GRANTS_DIR" 2>/dev/null)" ]
}

# ── P1 jwt-mint ────────────────────────────────────────────────────────

@test "jwt-mint: con umask 022 la base y su directorio quedan privados" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  ( umask 022; bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
                bash "$REPO_ROOT/scripts/jwt-mint.sh" create --name a --scope read >/dev/null )
  [ "$(stat -c %a "$PROJECT_ROOT/.savia")" = "700" ]
  [ "$(stat -c %a "$PROJECT_ROOT/.savia/api-keys.db")" = "600" ]
}

@test "jwt-mint: base legible por otros se rechaza antes de firmar" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
  prefix="$(bash "$REPO_ROOT/scripts/jwt-mint.sh" create --name a --scope read | awk '/key_prefix:/{print $2}')"
  chmod 644 "$PROJECT_ROOT/.savia/api-keys.db"
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" mint "$prefix"
  [ "$status" -ne 0 ]
  [[ "$output" != *eyJ* ]]
}

@test "jwt-mint: directorio propio abierto a otros se estrecha a 700 antes de usar la base" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
  chmod 755 "$PROJECT_ROOT/.savia"
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" list
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$PROJECT_ROOT/.savia")" = "700" ]
}

# ── Revisión r1 ────────────────────────────────────────────────────────

@test "verify-principal: settings.local.json roto NO verifica aunque exista unknown.session" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/sessions/unknown.session"
  echo 'esto no es json' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Principal verificado"* ]]
}

@test "verify-principal: settings.local.json sin session_id NO verifica aunque exista unknown.session" {
  fake_tree
  echo operadora > "$HOME/.savia/principal"
  mkdir -p "$HOME/.savia/sessions"
  date -u > "$HOME/.savia/sessions/unknown.session"
  echo '{}' > "$T/tree/.claude/settings.local.json"
  run bash "$VP"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Principal verificado"* ]]
}

@test "jwt-mint: list --json sin .savia devuelve data vacío y código 0" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" list --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ok":true'* ]]
  [[ "$output" == *'"data":[]'* ]]
}

@test "jwt-mint: mint sin .savia da un mensaje que dice que el directorio no existe" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" mint abc
  [ "$status" -ne 0 ]
  [[ "$output" != *"no es del usuario actual"* ]]
  [[ "$output" == *"no existe"* ]]
  [[ "$output" == *"init"* ]]
}

@test "jwt-mint: sin stat de GNU (macOS) una base 600 propia sigue siendo válida" {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT"
  bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
  mkdir -p "$T/bin"
  real_stat="$(command -v stat)"
  cat > "$T/bin/stat" <<STAT
#!/bin/bash
# Imita el stat de BSD: no conoce -c y usa -f %Lp
[[ "\$1" == "-c" ]] && exit 1
[[ "\$1" == "-f" && "\$2" == "%Lp" ]] && exec "$real_stat" -c %a "\$3"
exit 1
STAT
  chmod +x "$T/bin/stat"
  PATH="$T/bin:$PATH" run bash "$REPO_ROOT/scripts/jwt-mint.sh" list
  [ "$status" -eq 0 ]
}

# ── Revisión r2: estados de entrada vecinos (dir sin base, umask 022/077) ──

sin_base() {
  export PROJECT_ROOT="$T/proj"; mkdir -p "$PROJECT_ROOT/.savia"; chmod 700 "$PROJECT_ROOT/.savia"
  DB="$PROJECT_ROOT/.savia/api-keys.db"
}

@test "jwt-mint: .savia sin base, list --json (umask 022) da [] sin crear la base y luego init funciona" {
  sin_base
  umask 022
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" list --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"data":[]'* ]]
  [ ! -e "$DB" ]
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" init
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$DB")" = "600" ]
}

@test "jwt-mint: .savia sin base, list en texto (umask 022) no crea la base" {
  sin_base
  umask 022
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" list
  [ "$status" -eq 0 ]
  [ ! -e "$DB" ]
}

@test "jwt-mint: .savia sin base, mint (umask 022) pide init y no crea la base" {
  sin_base
  umask 022
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" mint abcdef12
  [ "$status" -ne 0 ]
  [[ "$output" == *"init"* ]]
  [ ! -e "$DB" ]
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" init
  [ "$status" -eq 0 ]
}

@test "jwt-mint: .savia sin base, revoke (umask 022) pide init y no crea la base" {
  sin_base
  umask 022
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" revoke abcdef12
  [ "$status" -ne 0 ]
  [[ "$output" == *"init"* ]]
  [ ! -e "$DB" ]
  run bash "$REPO_ROOT/scripts/jwt-mint.sh" init
  [ "$status" -eq 0 ]
}

@test "jwt-mint: init y create dejan la base en 600 con umask 022 y con 077" {
  for um in 022 077; do
    export PROJECT_ROOT="$T/proj$um"; mkdir -p "$PROJECT_ROOT"
    ( umask "$um"; bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
      bash "$REPO_ROOT/scripts/jwt-mint.sh" create --name a >/dev/null )
    [ "$(stat -c %a "$PROJECT_ROOT/.savia/api-keys.db")" = "600" ]
    [ "$(stat -c %a "$PROJECT_ROOT/.savia")" = "700" ]
  done
}

@test "jwt-mint: base existente con permisos 644 se rechaza en list, mint y revoke con el aviso de rotar" {
  sin_base
  bash "$REPO_ROOT/scripts/jwt-mint.sh" init >/dev/null
  chmod 644 "$DB"
  for c in "list" "mint abcdef12" "revoke abcdef12"; do
    run bash "$REPO_ROOT/scripts/jwt-mint.sh" $c
    [ "$status" -ne 0 ]
    [[ "$output" == *"600"* ]]
  done
}
