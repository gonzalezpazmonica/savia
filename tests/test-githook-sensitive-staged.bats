#!/usr/bin/env bats
# `.githooks/pre-commit` paso 3: una ruta N3+ de config/sensitive-paths.yaml no entra en un commit,
# sea cual sea la orden que la puso en stage (git add desde Bash, script, git -C...).
# block-sensitive-tracking.sh solo mira Edit/Write y no está registrado; esta puerta decide git.
# Commits de verdad en repos temporales con core.hooksPath .githooks.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME"
  unset SAVIA_ALLOW_MAIN_COMMIT CLAUDE_PROJECT_DIR
  export SAVIA_TURN_SDLC_LOG_DIR="$BATS_TEST_TMPDIR/log"
  R="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$R/.githooks" "$R/config" "$R/scripts"
  git -C "$R" init -q -b agent/t
  git -C "$R" config user.email t@example.com
  git -C "$R" config user.name t
  git -C "$R" config commit.gpgsign false
  echo base > "$R/f.txt"; git -C "$R" add -A; git -C "$R" commit -q -m base
  cp "$ROOT/.githooks/pre-commit" "$R/.githooks/"
  cp "$ROOT/config/sensitive-paths.yaml" "$R/config/"
  cp "$ROOT/scripts/check-staged-sensitive.sh" "$R/scripts/" 2>/dev/null || true
  git -C "$R" config core.hooksPath .githooks
}

commits() { git -C "$R" rev-list --count HEAD; }
poner() { mkdir -p "$R/$(dirname "$1")"; echo "$RANDOM" > "$R/$1"; git -C "$R" add -f "$1"; }

@test "perfil activo en stage: el commit se bloquea y nombra la ruta" {
  poner .claude/profiles/active-user.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [[ "$output" == *".claude/profiles/active-user.md"* ]]
  [ "$(commits)" -eq 1 ]
}

@test "ruta N4 y N3 con comodin: bloqueadas" {
  poner data/relacion/pareja.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  git -C "$R" reset -q
  poner projects/alfa/private/secreto.md
  run git -C "$R" commit -m y
  [ "$status" -ne 0 ]
  [ "$(commits)" -eq 1 ]
}

@test "una ruta ordinaria junto a una sensible: se bloquea todo el commit" {
  poner src/ok.py
  poner .claude/rules/pm-config.local.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [ "$(commits)" -eq 1 ]
}

@test "ruta de la allowlist: pasa" {
  poner tests/fixtures/data/relacion/ejemplo.md
  run git -C "$R" commit -m x
  [ "$status" -eq 0 ]
  [ "$(commits)" -eq 2 ]
}

@test "ruta ordinaria: pasa" {
  poner src/ok.py
  run git -C "$R" commit -m x
  [ "$status" -eq 0 ]
}

@test "sacar del repo un fichero sensible ya rastreado: pasa" {
  poner .claude/profiles/active-user.md
  git -C "$R" -c core.hooksPath=/dev/null commit -q -m previo
  git -C "$R" rm -q --cached .claude/profiles/active-user.md
  run git -C "$R" commit -m quitar
  [ "$status" -eq 0 ]
}

@test "sin config/sensitive-paths.yaml no hay nada que comprobar" {
  rm -f "$R/config/sensitive-paths.yaml"
  poner .claude/profiles/active-user.md
  run git -C "$R" commit -m x
  [ "$status" -eq 0 ]
}
