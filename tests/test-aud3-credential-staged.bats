#!/usr/bin/env bats
# Auditoría externa 3 (credential-leak-hooks): control del índice N3/N4 (script nuevo).
# y del control de seguimiento N3+. Tests de comportamiento con entradas JSON sintéticas en un
# directorio temporal; ningún token es real (se montan en ejecución).
# AUD3_HOOKS_DIR / AUD3_GITHOOKS_DIR permiten probar una copia parcheada de los hooks.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  H="${AUD3_HOOKS_DIR:-$REPO/.claude/hooks}"
  GH="${AUD3_GITHOOKS_DIR:-$REPO/.githooks}"
  export SAVIA_HOOK_PROFILE=standard
  unset SAVIA_PAT_BLOCK SAVIA_SENSITIVE_TRACKING
  R="$BATS_TEST_TMPDIR/r"
  mkdir -p "$R/conf" "$R/tests/x" "$R/mytests" "$R/secrets" "$R/ignored" "$R/config" "$R/projects/alfa/private"
  git -C "$R" init -q
  printf 'ignored/\n' > "$R/.gitignore"
  ln -s ../conf "$R/tests/link"
  ln -s projects "$R/proj-link"
}

setup_sens() {
  cp "$REPO/config/sensitive-paths.yaml" "$R/config/sensitive-paths.yaml"
}

# ── Hallazgo 1: el índice de git se valida contra el registro N3/N4 ──────────
staged_check() { (cd "$R" && bash "${AUD3_STAGED_CHECK:-$REPO/scripts/check-staged-sensitive-paths.sh}"); }

@test "staged: una ruta N3 en el índice bloquea (salida 1) y nombra la ruta" {
  setup_sens
  echo x > "$R/projects/alfa/private/a.md"
  git -C "$R" add -f projects/alfa/private/a.md
  run staged_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"projects/alfa/private/a.md"* ]]
}

@test "staged: ruta N4 en el índice bloquea" {
  setup_sens
  mkdir -p "$R/data/relacion"; echo x > "$R/data/relacion/l.jsonl"
  git -C "$R" add -f data/relacion/l.jsonl
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged (control): fichero normal y allowlist no bloquean" {
  setup_sens
  echo x > "$R/conf/a.txt"; git -C "$R" add conf/a.txt
  mkdir -p "$R/tests/fixtures/data/relacion"; echo x > "$R/tests/fixtures/data/relacion/f"; git -C "$R" add tests/fixtures
  run staged_check
  [ "$status" -eq 0 ]
}

@test "staged: registro ausente bloquea (fail-closed)" {
  # setup no copia el registro: el repo temporal no lo tiene
  [ ! -e "$R/config/sensitive-paths.yaml" ]
  run staged_check
  [ "$status" -eq 1 ]
  [[ "$output" == *"falta"* ]]
}

@test "staged: registro incompleto bloquea aunque no haya rutas en el índice" {
  printf 'levels: {}\nallowlist: {paths: []}\n' > "$R/config/sensitive-paths.yaml"
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged: registro YAML inválido bloquea" {
  setup_sens
  printf '\nlevels: [\n' >> "$R/config/sensitive-paths.yaml"
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged: nivel con paths de tipo incorrecto bloquea" {
  setup_sens
  sed -i 's/paths: \[\]/paths: invalid/' "$R/config/sensitive-paths.yaml"
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged: claves YAML duplicadas bloquean" {
  setup_sens
  printf '\nlevels: {}\n' >> "$R/config/sensitive-paths.yaml"
  run staged_check
  [ "$status" -eq 1 ]
}

@test "staged: fallo del intérprete bloquea" {
  setup_sens
  mkdir -p "$R/bin"
  printf '#!/bin/sh\nexit 1\n' > "$R/bin/python3"
  chmod +x "$R/bin/python3"
  PATH="$R/bin:$PATH" run staged_check
  [ "$status" -eq 1 ]
}
