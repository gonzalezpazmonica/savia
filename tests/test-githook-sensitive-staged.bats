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
  cp "$ROOT/config/sensitive-paths.yaml" "$R/config/"
  echo base > "$R/f.txt"; git -C "$R" add -A; git -C "$R" commit -q -m base
  cp "$ROOT/.githooks/pre-commit" "$R/.githooks/"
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

# Cambio de tipo (estado T de git): sustituir un fichero rastreado por un enlace, o al revés, publica
# contenido nuevo y no puede salir del filtro del stage.
@test "sensible ya rastreado sustituido por un enlace simbólico (tipo T): bloqueado" {
  poner .claude/profiles/active-user.md
  git -C "$R" -c core.hooksPath=/dev/null commit -q -m previo
  rm "$R/.claude/profiles/active-user.md"
  ln -s /home/alguien/perfil.md "$R/.claude/profiles/active-user.md"
  git -C "$R" add -f .claude/profiles/active-user.md
  [[ "$(git -C "$R" diff --cached --name-status)" == T* ]]
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [[ "$output" == *".claude/profiles/active-user.md"* ]]
  [ "$(commits)" -eq 2 ]
}

@test "enlace rastreado en ruta sensible sustituido por un fichero (tipo T): bloqueado" {
  mkdir -p "$R/data/relacion"
  ln -s ../../f.txt "$R/data/relacion/pareja.md"
  git -C "$R" add -f data/relacion/pareja.md
  git -C "$R" -c core.hooksPath=/dev/null commit -q -m previo
  rm "$R/data/relacion/pareja.md"
  poner data/relacion/pareja.md
  [[ "$(git -C "$R" diff --cached --name-status)" == T* ]]
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [[ "$output" == *"data/relacion/pareja.md"* ]]
  [ "$(commits)" -eq 2 ]
}

@test "repo ajeno sin política ni scripts/ con hook global: puede commitear" {
  G="$BATS_TEST_TMPDIR/global-hooks"; mkdir -p "$G"
  cp "$ROOT/.githooks/pre-commit" "$G/"
  R2="$BATS_TEST_TMPDIR/ajeno"; mkdir -p "$R2"
  git -C "$R2" init -q -b agent/t
  git -C "$R2" config user.email t@example.com; git -C "$R2" config user.name t
  git -C "$R2" config commit.gpgsign false
  git -C "$R2" config core.hooksPath "$G"
  echo a > "$R2/a.txt"; git -C "$R2" add -f a.txt
  run git -C "$R2" commit -m x
  [ "$status" -eq 0 ]
  [ "$(git -C "$R2" rev-list --count HEAD)" -eq 1 ]
}

@test "repo con política y hook global: el script se resuelve junto al hook y bloquea" {
  S="$BATS_TEST_TMPDIR/savia"; mkdir -p "$S/.githooks" "$S/scripts"
  cp "$ROOT/.githooks/pre-commit" "$S/.githooks/"
  cp "$ROOT/scripts/check-staged-sensitive.sh" "$S/scripts/"
  rm -f "$R/scripts/check-staged-sensitive.sh"
  git -C "$R" config core.hooksPath "$S/.githooks"
  poner .claude/profiles/active-user.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [[ "$output" == *".claude/profiles/active-user.md"* ]]
}

@test "borrar la política del árbol de trabajo no deja commitear un perfil sensible" {
  rm -f "$R/config/sensitive-paths.yaml"
  poner .claude/profiles/active-user.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
  [[ "$output" == *".claude/profiles/active-user.md"* ]]
}

@test "borrar la política en stage tampoco debilita: manda la de HEAD" {
  git -C "$R" rm -q --cached config/sensitive-paths.yaml
  poner .claude/profiles/active-user.md
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
}

@test "falta el script de comprobación: el hook falla cerrado" {
  rm -f "$R/scripts/check-staged-sensitive.sh"
  poner src/ok.py
  run git -C "$R" commit -m x
  [ "$status" -ne 0 ]
}

@test "si git diff --cached falla, el checker falla cerrado (no da paso sin revisar el stage)" {
  poner src/ok.py
  SHIM="$BATS_TEST_TMPDIR/shim"; mkdir -p "$SHIM"
  REALGIT="$(command -v git)"
  cat > "$SHIM/git" <<SH
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" = "--cached" ] && { echo "fatal: simulado" >&2; exit 128; }; done
exec "$REALGIT" "\$@"
SH
  chmod +x "$SHIM/git"
  PATH="$SHIM:$PATH" run bash "$ROOT/scripts/check-staged-sensitive.sh" "$R"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no se pudo leer el stage"* ]]
}
