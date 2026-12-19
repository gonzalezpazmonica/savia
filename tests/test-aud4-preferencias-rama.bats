#!/usr/bin/env bats
# Auditoría externa aud4 (preferencias/rama): savia-branch.sh y savia-workspace.sh.
# Todo en directorios temporales; sin red ni ~/.savia.

BRANCH="${BATS_TEST_DIRNAME}/../scripts/savia-branch.sh"
WORKSPACE="${BATS_TEST_DIRNAME}/../scripts/savia-workspace.sh"

setup() {
  T="$(mktemp -d)"
  REPO="$T/repo"
  git init -q -b main "$REPO"
  git -C "$REPO" config user.email t@example.com
  git -C "$REPO" config user.name T
  echo base > "$REPO/README.md"
  git -C "$REPO" add README.md
  git -C "$REPO" commit -q -m init
}

teardown() { [[ -n "${T:-}" ]] && rm -r "$T"; }

@test "write: ruta con .. no escapa del worktree ni toca ficheros externos" {
  echo ORIGINAL > "$T/victim.txt"
  run bash "$BRANCH" write "$REPO" main "../$(basename "$T")/victim.txt" COMPROMISED
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.txt")" = "ORIGINAL" ]
}

@test "write: ruta absoluta rechazada y fichero externo intacto" {
  echo ORIGINAL > "$T/victim.txt"
  run bash "$BRANCH" write "$REPO" main "$T/victim.txt" COMPROMISED
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.txt")" = "ORIGINAL" ]
}

@test "write: ruta interna normal sigue funcionando" {
  git -C "$REPO" branch user/alice
  run bash "$BRANCH" write "$REPO" user/alice "a/b/ok.md" hola
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" show user/alice:a/b/ok.md)" = "hola" ]
}

@test "write: enlace simbólico versionado que apunta fuera no deja escribir fuera" {
  echo ORIGINAL > "$T/victim.txt"
  ln -s "$T" "$REPO/out"
  git -C "$REPO" add out
  git -C "$REPO" commit -q -m link
  run bash "$BRANCH" write "$REPO" main "out/victim.txt" COMPROMISED
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim.txt")" = "ORIGINAL" ]
}

@test "write: rama humana (feature/*) rechazada" {
  git -C "$REPO" branch feature/human
  run bash "$BRANCH" write "$REPO" feature/human x.txt payload
  [ "$status" -ne 0 ]
  run git -C "$REPO" show feature/human:x.txt
  [ "$status" -ne 0 ]
}

@test "ensure-orphan: no crea ramas humanas (feature/*)" {
  run bash "$BRANCH" ensure-orphan "$REPO" feature/human
  [ "$status" -ne 0 ]
  run git -C "$REPO" rev-parse --verify feature/human
  [ "$status" -ne 0 ]
}

@test "ensure-orphan: user/*, team/* y exchange siguen funcionando" {
  run bash "$BRANCH" ensure-orphan "$REPO" user/alice
  [ "$status" -eq 0 ]
  run bash "$BRANCH" ensure-orphan "$REPO" team/backend
  [ "$status" -eq 0 ]
  run bash "$BRANCH" ensure-orphan "$REPO" exchange
  [ "$status" -eq 0 ]
}

@test "ensure-orphan: nombre de rama con .. rechazado" {
  run bash "$BRANCH" ensure-orphan "$REPO" "user/../x"
  [ "$status" -ne 0 ]
}

@test "workspace: AGENTS.md enlazado a .gitignore no destruye las reglas de exclusión" {
  W="$T/ws"; mkdir -p "$W/r1"
  git -C "$W/r1" init -q
  printf '.env\n' > "$W/.gitignore"
  git -C "$W" init -q
  ln -s .gitignore "$W/AGENTS.md"
  run env SAVIA_HOME_OVERRIDE="$T/home" bash "$WORKSPACE" "$W"
  [ "$status" -ne 0 ]
  grep -qx '.env' "$W/.gitignore"
  git -C "$W" check-ignore -q .env
}

@test "workspace: AGENTS.md normal se genera y se reescribe" {
  W="$T/ws"; mkdir -p "$W/r1"
  git -C "$W/r1" init -q
  run env SAVIA_HOME_OVERRIDE="$T/home" bash "$WORKSPACE" "$W"
  [ "$status" -eq 0 ]
  [ -f "$W/AGENTS.md" ] && [ ! -L "$W/AGENTS.md" ]
  run env SAVIA_HOME_OVERRIDE="$T/home" bash "$WORKSPACE" "$W"
  [ "$status" -eq 0 ]
}
