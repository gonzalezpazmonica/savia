#!/usr/bin/env bats
# Pruebas adversariales cruzadas del pre-commit de rutas sensibles.
# Ref: encargo intensivo codex-tdd-precommit-sensibles (2026-12-15).
# Estrategia: cada caso crea un repositorio git aislado, instala una copia del hook
# y comprueba el commit real; incluye política HEAD/index, fail-closed, allowlist,
# borrados y nombres que suelen romper el parseo de rutas.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
HOOK_SOURCE="$REPO_ROOT/.githooks/pre-commit"
CHECKER_SOURCE="$REPO_ROOT/scripts/check-staged-sensitive.sh"

setup() {
  # Sin variable (CI, ejecución local sin caché dedicada) se usa el tmp de BATS.
  CODEX_SENSITIVE_TMP_ROOT="${CODEX_SENSITIVE_TMP_ROOT:-${BATS_TMPDIR:-${TMPDIR:-/tmp}}/codex-sensitive}"
  mkdir -p "$CODEX_SENSITIVE_TMP_ROOT"
  CASE_ROOT="$(mktemp -d "$CODEX_SENSITIVE_TMP_ROOT/case.XXXXXX")"
  REPO="$CASE_ROOT/repo"
  HOOKS="$CASE_ROOT/hooks"
  mkdir -p "$REPO" "$HOOKS" "$REPO/scripts"
  cp "$HOOK_SOURCE" "$HOOKS/pre-commit"
  chmod +x "$HOOKS/pre-commit"
  cp "$CHECKER_SOURCE" "$REPO/scripts/check-staged-sensitive.sh"
  chmod +x "$REPO/scripts/check-staged-sensitive.sh"
  git -C "$REPO" init -q -b agent/codex-sensitive-tests
  git -C "$REPO" config user.name "Codex test"
  git -C "$REPO" config user.email "codex-test@example.invalid"
  git -C "$REPO" config core.hooksPath "$HOOKS"
}

teardown() {
  rm -rf "$CASE_ROOT"
}

seed_policy() {
  mkdir -p "$REPO/config"
  cp "$REPO_ROOT/config/sensitive-paths.yaml" "$REPO/config/sensitive-paths.yaml"
  printf 'baseline\n' > "$REPO/baseline.txt"
  git -C "$REPO" add config/sensitive-paths.yaml baseline.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "seed policy"
}

seed_custom_policy() {
  mkdir -p "$REPO/config"
  cat > "$REPO/config/sensitive-paths.yaml" <<'YAML'
version: "1"
levels:
  N4:
    paths:
      - "none/**"
  N3:
    paths:
      - "tests/**"
  N2:
    paths: []
allowlist:
  paths:
    - "tests/fixtures/**"
YAML
  printf 'baseline\n' > "$REPO/baseline.txt"
  git -C "$REPO" add config/sensitive-paths.yaml baseline.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "seed custom policy"
}

seed_catchall_policy() {
  mkdir -p "$REPO/config"
  cat > "$REPO/config/sensitive-paths.yaml" <<'YAML'
version: "1"
levels:
  N4:
    paths:
      - "none/**"
  N3:
    paths:
      - "*"
  N2:
    paths: []
allowlist:
  paths: []
YAML
  printf 'baseline\n' > "$REPO/baseline.txt"
  git -C "$REPO" add config/sensitive-paths.yaml baseline.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "seed catch-all policy"
}

commit_staged() {
  git -C "$REPO" commit -m "exercise sensitive-path hook"
}

@test "bloquea un fichero sensible listado cuando se añade al índice" {
  seed_policy
  mkdir -p "$REPO/.claude/rules"
  printf 'private\n' > "$REPO/.claude/rules/pm-config.local.md"
  git -C "$REPO" add -- .claude/rules/pm-config.local.md

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"SENSIBLE: commit bloqueado"* ]]
  [[ "$output" == *".claude/rules/pm-config.local.md"* ]]
}

@test "usa la política de HEAD y no una copia debilitada sin preparar" {
  seed_policy
  cat > "$REPO/config/sensitive-paths.yaml" <<'YAML'
version: "1"
levels:
  N4:
    paths: []
  N3:
    paths: []
  N2:
    paths: []
allowlist:
  paths: []
YAML
  mkdir -p "$REPO/.claude/rules"
  printf 'private\n' > "$REPO/.claude/rules/pm-config.local.md"
  git -C "$REPO" add -- .claude/rules/pm-config.local.md

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *".claude/rules/pm-config.local.md"* ]]
}

@test "falla cerrado con motivo explícito si falta el guion en un repo con política" {
  seed_policy
  rm -f "$REPO/scripts/check-staged-sensitive.sh"
  rm -f "$CASE_ROOT/scripts/check-staged-sensitive.sh"
  printf 'ordinary change\n' > "$REPO/ordinary.txt"
  git -C "$REPO" add ordinary.txt

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"falta scripts/check-staged-sensitive.sh"* ]]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "el checker falla cerrado con motivo explícito si no encuentra configuración" {
  printf 'baseline\n' > "$REPO/baseline.txt"
  git -C "$REPO" add baseline.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "repo without policy"

  run bash "$CHECKER_SOURCE" "$REPO"

  [ "$status" -ne 0 ]
  [[ "$output" == *"no hay política config/sensitive-paths.yaml"* ]]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "permite commit en repo ajeno sin política que hereda core.hooksPath" {
  printf 'ordinary change\n' > "$REPO/ordinary.txt"
  git -C "$REPO" add ordinary.txt

  run commit_staged

  [ "$status" -eq 0 ]
  [ -f "$REPO/ordinary.txt" ]
}

@test "la allowlist prevalece sobre un patrón sensible coincidente" {
  seed_custom_policy
  mkdir -p "$REPO/tests/fixtures"
  printf 'fixture\n' > "$REPO/tests/fixtures/private.txt"
  git -C "$REPO" add -- tests/fixtures/private.txt

  run commit_staged

  [ "$status" -eq 0 ]
  [ -f "$REPO/tests/fixtures/private.txt" ]
}

@test "permite retirar del repositorio un fichero sensible ya versionado" {
  seed_policy
  mkdir -p "$REPO/.claude/rules"
  printf 'private\n' > "$REPO/.claude/rules/pm-config.local.md"
  git -C "$REPO" add -- .claude/rules/pm-config.local.md
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "seed sensitive file"
  git -C "$REPO" rm -q -- .claude/rules/pm-config.local.md

  run commit_staged

  [ "$status" -eq 0 ]
  [ ! -e "$REPO/.claude/rules/pm-config.local.md" ]
}

@test "un nombre sensible con espacios no esquiva el bloqueo" {
  seed_custom_policy
  mkdir -p "$REPO/tests"
  printf 'sensitive\n' > "$REPO/tests/secret with spaces.txt"
  git -C "$REPO" add -- "tests/secret with spaces.txt"

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"tests/secret with spaces.txt"* ]]
}

@test "un nombre sensible con salto de línea no esquiva el bloqueo" {
  seed_custom_policy
  mkdir -p "$REPO/tests"
  filename=$'tests/secret\nwith-newline.txt'
  printf 'sensitive\n' > "$REPO/$filename"
  git -C "$REPO" add -- "$filename"

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"SENSIBLE: commit bloqueado"* ]]
  [[ "$output" == *"tests/secret"*"with-newline.txt"* ]]
}

@test "un nombre sensible con prefijo guion no esquiva el bloqueo" {
  seed_catchall_policy
  printf 'sensitive\n' > "$REPO/-secret.txt"
  git -C "$REPO" add -- -secret.txt

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"-secret.txt"* ]]
}

@test "bloquea una política debilitada incluida en el mismo commit" {
  seed_policy
  cat > "$REPO/config/sensitive-paths.yaml" <<'YAML'
version: "1"
levels:
  N4:
    paths: []
  N3:
    paths: []
  N2:
    paths: []
allowlist:
  paths: []
YAML
  git -C "$REPO" add config/sensitive-paths.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"política"* ]]
  [[ "$output" == *"debilita"* ]]
}

@test "bloquea una política staged que amplía la allowlist" {
  seed_policy
  printf '    - "**"\n' >> "$REPO/config/sensitive-paths.yaml"
  git -C "$REPO" add config/sensitive-paths.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"debilita"* ]]
}

@test "bloquea una política staged con comodín entre comillas simples junto a un fichero protegido" {
  seed_policy
  printf "    - '*'\n" >> "$REPO/config/sensitive-paths.yaml"
  mkdir -p "$REPO/data/relacion"
  printf 's\n' > "$REPO/data/relacion/secreto.txt"
  git -C "$REPO" add config/sensitive-paths.yaml data/relacion/secreto.txt

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"debilita"* ]]
}

@test "bloquea una política staged malformada sin secciones reconocibles" {
  seed_policy
  printf 'garbage: true\n' > "$REPO/config/sensitive-paths.yaml"
  git -C "$REPO" add config/sensitive-paths.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "permite una política staged que solo añade patrones y aplica los nuevos" {
  seed_policy
  sed -i 's|      - "data/relacion/\*\*"|      - "data/relacion/**"\n      - "nuevo/**"|' "$REPO/config/sensitive-paths.yaml"
  mkdir -p "$REPO/nuevo"
  printf 'x\n' > "$REPO/nuevo/a.txt"
  git -C "$REPO" add config/sensitive-paths.yaml
  run commit_staged
  [ "$status" -eq 0 ]

  git -C "$REPO" add -- nuevo/a.txt
  run commit_staged
  [ "$status" -ne 0 ]
  [[ "$output" == *"nuevo/a.txt"* ]]
}

@test "bloquea eliminar la política del índice (git rm)" {
  seed_policy
  git -C "$REPO" rm -q config/sensitive-paths.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "bloquea renombrar la política (git mv)" {
  seed_policy
  git -C "$REPO" mv config/sensitive-paths.yaml config/otro.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "bloquea una política staged vacía" {
  seed_policy
  : > "$REPO/config/sensitive-paths.yaml"
  git -C "$REPO" add config/sensitive-paths.yaml

  run commit_staged

  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

first_commit_with_policy() { # $1 contenido de la política
  mkdir -p "$REPO/config"
  printf '%s' "$1" > "$REPO/config/sensitive-paths.yaml"
  mkdir -p "$REPO/.claude/rules"
  printf 's\n' > "$REPO/.claude/rules/pm-config.local.md"
  git -C "$REPO" add config/sensitive-paths.yaml .claude/rules/pm-config.local.md
  commit_staged
}

@test "primer commit: política malformada sin levels falla cerrado" {
  run first_commit_with_policy $'garbage: true\n'
  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "primer commit: política vacía falla cerrado" {
  run first_commit_with_policy ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "primer commit: levels sin ningún patrón falla cerrado" {
  run first_commit_with_policy $'levels:\n  N4:\n    paths: []\nallowlist:\n  paths:\n    - "**"\n'
  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "primer commit: política válida bloquea la ruta sensible" {
  run first_commit_with_policy "$(cat "$REPO_ROOT/config/sensitive-paths.yaml")"
  [ "$status" -ne 0 ]
  [[ "$output" == *"pm-config.local.md"* ]]
}

@test "primer commit: allowlist con comodín que cubre rutas sensibles falla cerrado" {
  run first_commit_with_policy $'levels:\n  N3:\n    paths:\n      - ".claude/rules/pm-config.local.md"\nallowlist:\n  paths:\n    - "*"\n'
  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "política nueva sobre HEAD sin política: allowlist amplia falla cerrado" {
  printf 'b\n' > "$REPO/baseline.txt"
  git -C "$REPO" add baseline.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm base
  run first_commit_with_policy $'levels:\n  N3:\n    paths:\n      - ".claude/rules/pm-config.local.md"\nallowlist:\n  paths:\n    - "**"\n'
  [ "$status" -ne 0 ]
  [[ "$output" == *"falla cerrado"* ]]
}

@test "primer commit: allowlist acotada a fixtures sigue permitida" {
  run first_commit_with_policy $'levels:\n  N3:\n    paths:\n      - ".claude/rules/pm-config.local.md"\nallowlist:\n  paths:\n    - "tests/fixtures/**"\n'
  [[ "$output" == *"pm-config.local.md"* ]]
  [[ "$output" != *"falla cerrado"* ]]
}
