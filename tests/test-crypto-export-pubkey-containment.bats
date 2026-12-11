#!/usr/bin/env bats
# Auditoría Codex bc04e00 P2: export-pubkey escapa de la ruta prevista.
# El handle se concatena en pubkeys/${handle}.pem sin validar y savia-branch.sh
# escribe esa ruta en un worktree temporal antes de que git add la valide.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export HOME="$T/home"
  mkdir -p "$HOME/.pm-workspace/savia-keys" "$T/wt"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.local
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.local
  # Los worktrees temporales de savia-branch.sh nacen en $TMPDIR (= $T/wt):
  # un escape con ../ aterriza en $T, dentro del sandbox del test.
  export TMPDIR="$T/wt"
  echo "PUBKEY-CONTENT" > "$HOME/.pm-workspace/savia-keys/public.pem"
  REPO="$T/repo"
  git init -q -b main "$REPO"
  git -C "$REPO" commit -q --allow-empty -m init
}

teardown() { rm -rf "$T"; }

@test "handle con ../ no escribe fuera del worktree" {
  run bash "$REPO_ROOT/scripts/savia-crypto.sh" export-pubkey "$REPO" "../../../marker"
  [ "$status" -ne 0 ]
  [ ! -e "$T/marker.pem" ]
}

@test "handle con barra se rechaza y no crea nada en main" {
  run bash "$REPO_ROOT/scripts/savia-crypto.sh" export-pubkey "$REPO" "a/b"
  [ "$status" -ne 0 ]
  [ -z "$(git -C "$REPO" ls-tree -r --name-only main | grep pubkeys || true)" ]
}

@test "savia-branch write rechaza ruta que escapa del worktree" {
  run bash "$REPO_ROOT/scripts/savia-branch.sh" write "$REPO" main "pubkeys/../../../marker.pem" "x" "m"
  [ "$status" -ne 0 ]
  [ ! -e "$T/marker.pem" ]
}

@test "handle legítimo sigue exportando la clave" {
  run bash "$REPO_ROOT/scripts/savia-crypto.sh" export-pubkey "$REPO" "alice"
  [ "$status" -eq 0 ]
  run git -C "$REPO" show main:pubkeys/alice.pem
  [ "$status" -eq 0 ]
  [[ "$output" == *PUBKEY-CONTENT* ]]
}
