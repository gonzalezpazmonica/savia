#!/usr/bin/env bats
# BATS tests: scripts/mutation-audit.sh con suites que llaman a git y a los
# consumidores del objetivo (lección L15, auditoría de #1724).
#
# El árbol aislado debe ser un repo git propio: la línea base sale verde con
# una suite que usa `git rev-parse`/`git ls-files` y un consumidor, un mutante
# obvio muere, y el repo de origen (ni su .git ni sus hooks) no se toca.
#
# Ref: SE-035, docs/rules/domain/checker-fail-closed.md
# Safety: script under test `set -uo pipefail`.

SCRIPT_ABS=""

setup() {
  SCRIPT_ABS="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/scripts/mutation-audit.sh"
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  REPO="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$REPO/scripts/lib" "$REPO/tests"
  git -C "$REPO" init -q
  git -C "$REPO" config user.name test
  git -C "$REPO" config user.email test@example.invalid
  git -C "$REPO" config commit.gpgsign false
  git -C "$REPO" config core.hooksPath .git/hooks

  # Objetivo: biblioteca sourced con una sola línea candidata (la suma); sin
  # shebang, que el selector de líneas también tomaría por candidata.
  cat > "$REPO/scripts/lib/suma.sh" <<'EOF'
suma() { echo $(( $1 + $2 )); }
EOF
  # Consumidor del objetivo.
  cat > "$REPO/scripts/cli.sh" <<'EOF'
#!/usr/bin/env bash
. "$(dirname "${BASH_SOURCE[0]}")/lib/suma.sh"
suma "$1" "$2"
EOF
  # Suite que llama a git y al consumidor. Los @test se escriben como «#TEST» y se
  # convierten después: bats 1.9 reescribe cualquier línea «@test» en columna 0, también
  # dentro de este heredoc, y deja este fichero con 4 tests de 7 (nocturna de 2026-12-04).
  cat > "$REPO/tests/test-suma.bats" <<'EOF'
#!/usr/bin/env bats
setup() { ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd -P)"; }
#TEST "el árbol es su propio repo git" {
  run git -C "$ROOT" rev-parse --show-toplevel
  [ "$status" -eq 0 ]
  [ "$output" = "$ROOT" ]
}
#TEST "el objetivo y el consumidor están versionados" {
  run git -C "$ROOT" ls-files --error-unmatch scripts/lib/suma.sh scripts/cli.sh
  [ "$status" -eq 0 ]
}
#TEST "el consumidor suma" {
  run bash "$ROOT/scripts/cli.sh" 2 3
  [ "$status" -eq 0 ]
  [ "$output" = "5" ]
}
EOF
  sed -i 's/^#TEST /@test /' "$REPO/tests/test-suma.bats"
  git -C "$REPO" add -A
  git -C "$REPO" commit -q -m init

  # Hooks instalados después del commit inicial: si mutation-audit commitea
  # con los hooks del repo de origen, dejan la marca.
  HOOK_MARK="$BATS_TEST_TMPDIR/hook-ran"
  printf '#!/bin/sh\ntouch "%s"\n' "$HOOK_MARK" > "$REPO/.git/hooks/pre-commit"
  printf '#!/bin/sh\ntouch "%s"\n' "$HOOK_MARK" > "$REPO/.git/hooks/post-commit"
  chmod +x "$REPO/.git/hooks/pre-commit" "$REPO/.git/hooks/post-commit"
  cd "$REPO"
}

teardown() { cd /; }

@test "línea base verde con suite que usa git y consumidor; el mutante muere" {
  run bash "$SCRIPT_ABS" --target scripts/lib/suma.sh --tests tests/test-suma.bats --mutants 1 --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"execution":"real"'* ]]
  [[ "$output" == *'"executed":1'* ]]
  [[ "$output" == *'"killed":1'* ]]
  [[ "$output" == *'"verdict":"PASS"'* ]]
}

@test "el repo de origen queda intacto: HEAD, índice, árbol y hooks" {
  local head_before; head_before="$(git -C "$REPO" rev-parse HEAD)"
  run bash "$SCRIPT_ABS" --target scripts/lib/suma.sh --tests tests/test-suma.bats --mutants 1 --json
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" rev-parse HEAD)" = "$head_before" ]
  [ "$(git -C "$REPO" rev-list --count HEAD)" = "1" ]
  [ -z "$(git -C "$REPO" status --porcelain)" ]
  [ ! -e "$HOOK_MARK" ]
  grep -q '\$1 + \$2' "$REPO/scripts/lib/suma.sh"
}

@test "los cambios sin commitear del objetivo entran en el árbol aislado" {
  # Objetivo roto solo en el working tree: la línea base debe verlo y abortar.
  printf 'suma() { echo $(( $1 * $2 )); }\n' > "$REPO/scripts/lib/suma.sh"
  run bash "$SCRIPT_ABS" --target scripts/lib/suma.sh --tests tests/test-suma.bats --mutants 1 --json
  [ "$status" -eq 3 ]
}

@test "las copias y mutantes no dejan restos en TMPDIR" {
  run bash "$SCRIPT_ABS" --target scripts/lib/suma.sh --tests tests/test-suma.bats --mutants 1 --json
  [ "$status" -eq 0 ]
  run bash -c 'ls -d "$TMPDIR"/mutation-audit-* 2>/dev/null'
  [ -z "$output" ]
}
