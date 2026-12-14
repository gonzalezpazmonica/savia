#!/usr/bin/env bats
# Auditoría externa aud3 (2026-12-14): vault.sh restore borraba originales sin
# comprobar el clon; export anunciaba éxito con tar roto. Todo en tmp.

VAULT_SH="$BATS_TEST_DIRNAME/../../scripts/vault.sh"

setup() {
  T=$(mktemp -d)
  export HOME="$T/home"
  mkdir -p "$HOME"
  export VAULT_PATH="$T/vault"
  WS="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  # worktree falso: vault.sh calcula WORKSPACE_ROOT desde su ruta
  FAKE="$T/ws"
  mkdir -p "$FAKE/scripts" "$FAKE/.claude/profiles/users/yo" "$FAKE/.claude/instincts"
  cp "$WS/scripts/vault.sh" "$WS/scripts/vault-ops.sh" "$FAKE/scripts/"
  cp -r "$WS/scripts/lib" "$FAKE/scripts/lib"
  printf 'active_slug: yo\n' > "$FAKE/.claude/profiles/active-user.md"
  echo "perfil original" > "$FAKE/.claude/profiles/users/yo/id.md"
  echo "{}" > "$FAKE/.claude/instincts/registry.json"
}

teardown() {
  rm -rf "$T"
}

@test "restore con clon fallido no borra perfil ni instincts" {
  run bash "$FAKE/scripts/vault.sh" restore "$T/no-existe.git"
  [ "$status" -ne 0 ]
  [ -f "$FAKE/.claude/profiles/users/yo/id.md" ]
  [ -f "$FAKE/.claude/instincts/registry.json" ]
}

@test "restore sin confirmacion no sustituye los originales" {
  git init -q -b main "$T/remoto"
  mkdir -p "$T/remoto/profile" "$T/remoto/instincts"
  echo "remoto" > "$T/remoto/profile/id.md"
  echo "{}" > "$T/remoto/instincts/registry.json"
  git -C "$T/remoto" add -A
  git -C "$T/remoto" -c user.email=a@b -c user.name=n commit -qm x
  run bash -c "printf 'no\n' | bash '$FAKE/scripts/vault.sh' restore '$T/remoto'"
  [ "$status" -ne 0 ]
  [ -f "$FAKE/.claude/profiles/users/yo/id.md" ]
  [ ! -L "$FAKE/.claude/profiles/users/yo" ]
}

@test "restore confirmado conserva copia recuperable de los originales" {
  git init -q -b main "$T/remoto"
  mkdir -p "$T/remoto/profile" "$T/remoto/instincts"
  echo "remoto" > "$T/remoto/profile/id.md"
  echo "{}" > "$T/remoto/instincts/registry.json"
  git -C "$T/remoto" add -A
  git -C "$T/remoto" -c user.email=a@b -c user.name=n commit -qm x
  run bash -c "printf 'si\n' | bash '$FAKE/scripts/vault.sh' restore '$T/remoto'"
  [ "$status" -eq 0 ]
  [ -L "$FAKE/.claude/profiles/users/yo" ]
  run bash -c "cat \"$FAKE\"/.claude/profiles/users/yo.pre-restore-*/id.md"
  [ "$output" = "perfil original" ]
}

@test "export con tar roto no anuncia exito ni deja archivo" {
  mkdir -p "$VAULT_PATH/.git"
  mkdir -p "$T/shim"
  printf '#!/bin/bash\nexit 1\n' > "$T/shim/tar"; chmod +x "$T/shim/tar"
  run bash -c "PATH='$T/shim':\$PATH; printf 'clave\n' | bash '$FAKE/scripts/vault.sh' export '$T/out.enc'"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out.enc" ]
  [[ "$output" != *"Exported"* ]]
}

@test "export correcto produce archivo descifrable con permisos 0600" {
  mkdir -p "$VAULT_PATH/.git"
  echo dato > "$VAULT_PATH/f.md"
  run bash -c "printf 'clave\n' | bash '$FAKE/scripts/vault.sh' export '$T/out.enc'"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$T/out.enc")" = "600" ]
  run bash -c "openssl enc -d -aes-256-cbc -pbkdf2 -iter 100000 -pass pass:clave -in '$T/out.enc' | tar tz"
  [[ "$output" == *"f.md"* ]]
}
