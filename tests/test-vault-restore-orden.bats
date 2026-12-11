#!/usr/bin/env bats
# vault-restore (scripts/vault-ops.sh do_restore): validar y preparar el
# reemplazo ANTES de sustituir perfil e instincts. Si falla, el original queda.
# Hallazgo P1 de la auditoría externa sobre main bc04e00.

setup() {
  REPO="$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d -t vrestore.XXXXXX)"
  WS="$T/ws"
  mkdir -p "$WS/scripts" "$WS/.claude/profiles/users/alice" "$WS/.claude/instincts"
  cp "$REPO/scripts/vault.sh" "$REPO/scripts/vault-ops.sh" "$WS/scripts/"
  printf 'active_slug: alice\n' > "$WS/.claude/profiles/active-user.md"
  echo "perfil-local" > "$WS/.claude/profiles/users/alice/profile.md"
  echo "instinto-local" > "$WS/.claude/instincts/i.md"
  export VAULT_PATH="$T/vault"
  export HOME="$T/home"; mkdir -p "$HOME"
}

teardown() { [[ -n "${T:-}" ]] && rm -rf "$T"; }

# remoto git local; $1 = "completo" | "sin-instincts"
make_remote() {
  local r="$T/remote"
  mkdir -p "$r/profile"
  echo "perfil-remoto" > "$r/profile/profile.md"
  if [[ "$1" == "completo" ]]; then mkdir -p "$r/instincts"; echo "i-remoto" > "$r/instincts/i.md"; fi
  git -C "$r" init -q
  git -C "$r" config user.email t@local
  git -C "$r" config user.name t
  git -C "$r" add -A
  git -C "$r" commit -qm seed
  echo "$r"
}

@test "restore con remoto sin instincts/ deja perfil e instincts locales intactos" {
  r="$(make_remote sin-instincts)"
  run bash "$WS/scripts/vault.sh" restore "$r"
  [ "$status" -ne 0 ]
  [ -f "$WS/.claude/profiles/users/alice/profile.md" ]
  [ ! -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
  [ ! -L "$WS/.claude/instincts" ]
}

@test "restore con ln fallando deja los originales intactos" {
  r="$(make_remote completo)"
  mkdir -p "$T/bin"
  printf '#!/bin/sh\nexit 1\n' > "$T/bin/ln"; chmod +x "$T/bin/ln"
  PATH="$T/bin:$PATH" run bash "$WS/scripts/vault.sh" restore "$r"
  [ "$status" -ne 0 ]
  [ "$(cat "$WS/.claude/profiles/users/alice/profile.md")" = "perfil-local" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "instinto-local" ]
}

@test "restore correcto enlaza y conserva copia de lo sustituido" {
  r="$(make_remote completo)"
  run bash "$WS/scripts/vault.sh" restore "$r"
  [ "$status" -eq 0 ]
  [ -L "$WS/.claude/instincts" ]
  [ -L "$WS/.claude/profiles/users/alice" ]
  [ "$(cat "$WS/.claude/instincts/i.md")" = "i-remoto" ]
  run bash -c "cat $WS/.claude/instincts.restore-bak.*/i.md"
  [ "$output" = "instinto-local" ]
}
