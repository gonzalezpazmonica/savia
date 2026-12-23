#!/usr/bin/env bats
# test-savia-list-errores.bats — un fallo al listar una rama no es una lista
# vacía (auditoría 2026-12-23: bandeja de entrada y filtro de privacidad).
# Repositorios sintéticos en un directorio temporal; ningún remoto real.

BRANCH="scripts/savia-branch.sh"
PRIVACY="scripts/privacy-check-company.sh"
MESSAGING="scripts/savia-messaging.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPD="$(mktemp -d)"
  export HOME="$TMPD/home"
  mkdir -p "$HOME/.pm-workspace"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.local
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.local
  REPO="$TMPD/repo"
  git init -q -b main "$REPO"
  mkdir -p "$REPO/company/inbox" "$REPO/inbox/unread"
  echo hola > "$REPO/company/inbox/a.md"
  echo hola > "$REPO/inbox/unread/a.md"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m init
  git -C "$REPO" branch user/bob
  printf 'LOCAL_PATH=%s\nUSER_HANDLE=bob\n' "$REPO" > "$HOME/.pm-workspace/company-repo"
}

teardown() { rm -rf "$TMPD"; }

# El árbol raíz de la rama deja de poder leerse: la referencia existe, ls-tree falla.
romper_rama() {
  local tree
  tree=$(git -C "$REPO" rev-parse "$1^{tree}")
  rm -f "$REPO/.git/objects/${tree:0:2}/${tree:2}"
}

@test "list: rama o carpeta inexistente es una lista vacía, no un error" {
  run bash "$REPO_ROOT/$BRANCH" list "$REPO" user/nadie inbox/unread
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash "$REPO_ROOT/$BRANCH" list "$REPO" user/bob no-existe
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "list: rama ilegible o repositorio inválido es un error" {
  run bash "$REPO_ROOT/$BRANCH" list "$TMPD/no-es-repo" main company/inbox
  [ "$status" -ne 0 ]
  romper_rama main
  run bash "$REPO_ROOT/$BRANCH" list "$REPO" main company/inbox
  [ "$status" -ne 0 ]
}

@test "inbox: si no puede listar avisa y falla, no dice que no hay mensajes" {
  romper_rama user/bob
  run bash "$REPO_ROOT/$MESSAGING" inbox
  [ "$status" -ne 0 ]
  [[ "$output" != *"no unread messages"* ]]
  [[ "$output" != *"no new announcements"* ]]
}

@test "privacy check: un fallo del listado bloquea" {
  mkdir -p "$TMPD/scripts"
  cp "$REPO_ROOT/$PRIVACY" "$TMPD/scripts/"
  printf '#!/bin/sh\nexit 1\n' > "$TMPD/scripts/savia-branch.sh"
  # Sin rama local ni remota para el handle: el escaneo usa el listado.
  run bash "$TMPD/scripts/privacy-check-company.sh" "$REPO" carol
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot list"* ]]
  [[ "$output" != *"PASSED"* ]]
}

@test "privacy check: miembro sin rama todavía sigue pasando" {
  run bash "$REPO_ROOT/$PRIVACY" "$REPO" carol
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASSED"* ]]
}

@test "company status: bandeja ilegible se informa como desconocida, no como 0" {
  romper_rama user/bob
  run bash "$REPO_ROOT/scripts/company-repo.sh" status
  [[ "$output" == *"Inbox:"*"unknown"* ]]
  [[ "$output" != *"0 unread"* ]]
}
