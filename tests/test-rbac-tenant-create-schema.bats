#!/usr/bin/env bats
# rbac-tenant-create-schema — el rbac.yaml que escribe tenant-create.sh (listas multilínea)
# debe leerlo rbac-manager.sh igual que el que escribe él mismo (listas en línea).
# Hallazgo P2 de la auditoría externa de RBAC y tenants (2026-12-11).
# Mutantes que matan: (a) parse_yaml sin soporte de listas "- x" -> tests 1-3 en rojo;
# (b) rewrite_members que no retira los "- x" de members -> test 5 en rojo (lista multilínea
#     preexistente; tenant-create no escribe clave members, así que el test 4 no la ejercita);
# (c) grant que no verifica la escritura -> test 6 en rojo.
# SPEC: SPEC-SE-002 Multi-Tenant & RBAC

CREATE="scripts/enterprise/tenant-create.sh"
RBAC="scripts/rbac-manager.sh"

setup() {
  FAKE_ROOT=$(mktemp -d)
  export FAKE_ROOT
  export CLAUDE_PROJECT_DIR="$FAKE_ROOT"
  mkdir -p "$FAKE_ROOT/.claude/enterprise"
  bash "$CREATE" --slug acme --display "Acme" >/dev/null 2>&1
}

teardown() {
  rm -rf "$FAKE_ROOT"
  unset FAKE_ROOT CLAUDE_PROJECT_DIR
}

rbac() { bash "$RBAC" --project-dir "$FAKE_ROOT" --tenant acme "$@"; }

@test "tenant-create writes an rbac.yaml and the manager can list its commands" {
  [[ -f "$FAKE_ROOT/tenants/acme/rbac.yaml" ]]
  run rbac list
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"sprint-status"* ]]
}

@test "grant admin on a created tenant: check ALLOWs an admin command" {
  run rbac grant admin alice
  [[ "$status" -eq 0 ]]
  run rbac check alice rbac-manager
  [[ "$status" -eq 0 ]]
  [[ "$output" == "ALLOW" ]]
}

@test "created tenant: developer gets its own and inherited commands, not admin ones" {
  rbac grant developer bob
  run rbac check bob spec-generate
  [[ "$output" == "ALLOW" ]]
  run rbac check bob help
  [[ "$output" == "ALLOW" ]]
  run rbac check bob rbac-manager
  [[ "$output" == "DENY" ]]
}

@test "revoke on a created tenant removes the member and leaves no stray list items" {
  rbac grant admin alice
  run rbac check alice rbac-manager
  [[ "$output" == "ALLOW" ]]
  rbac revoke admin alice
  run rbac check alice rbac-manager
  [[ "$output" == "DENY" ]]
  ! grep -qE '^\s+- alice' "$FAKE_ROOT/tenants/acme/rbac.yaml"
}

@test "grant and revoke on a pre-existing multiline members list leave no stray list items" {
  cat > "$FAKE_ROOT/tenants/acme/rbac.yaml" <<'EOF'
roles:
  admin:
    inherits: []
    commands: [rbac-manager]
    members:
      - bob
      - carol
  viewer:
    inherits: []
    commands: [help]
EOF
  rbac grant admin alice
  run rbac check bob rbac-manager
  [[ "$output" == "ALLOW" ]]
  run rbac check alice rbac-manager
  [[ "$output" == "ALLOW" ]]
  ! grep -qE '^\s+- (bob|carol)' "$FAKE_ROOT/tenants/acme/rbac.yaml"
  rbac revoke admin bob
  run rbac check bob rbac-manager
  [[ "$output" == "DENY" ]]
  run rbac check carol rbac-manager
  [[ "$output" == "ALLOW" ]]
  ! grep -qE '^\s+- ' "$FAKE_ROOT/tenants/acme/rbac.yaml"
}

@test "grant to a role the file does not define fails (exit 1) instead of reporting success" {
  run rbac grant nosuchrole mallory
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"no se pudo verificar"* ]]
}
