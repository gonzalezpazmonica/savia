#!/usr/bin/env bats
# Ref: docs/rules/domain/nidos-protocol.md, docs/rules/domain/parallel-spec-execution.md
# Suite independiente (Codex), escrita sin ver test-nidos-fallo-git.bats.
# Aislado: todo cuelga del temporal del caso; nunca se crea un worktree.

setup() {
  export CASE_DIR="$BATS_TEST_TMPDIR/case"
  export HOME="$CASE_DIR/home"
  export NIDOS="$HOME/.savia/nidos"
  export FAKE_BIN="$CASE_DIR/bin"
  export GIT_LOG="$CASE_DIR/git.log"
  mkdir -p "$NIDOS" "$FAKE_BIN" "$CASE_DIR/repo"
  : > "$NIDOS/.registry"
  : > "$GIT_LOG"
  export FIXTURE_REPO="$CASE_DIR/repo"
  export GIT_MODE=ok
  cat > "$FAKE_BIN/git" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GIT_LOG"
case "$GIT_MODE:$*" in
  *":rev-parse --show-toplevel") printf '%s\n' "$FIXTURE_REPO"; exit 0 ;;
  *"status --porcelain")
    [[ "$GIT_MODE" == status-fail ]] && { echo 'fixture status failure' >&2; exit 71; }
    [[ "$GIT_MODE" == dirty ]] && { echo ' M tracked'; exit 0; }
    exit 0 ;;
  *"worktree remove "*)
    if [[ "$GIT_MODE" == remove-fail ]]; then echo 'fixture remove refused' >&2; exit 72; fi
    for arg in "$@"; do [[ -d "$arg" && "$arg" == "$CASE_DIR"/* ]] && rm -rf "$arg"; done
    exit 0 ;;
  *"worktree prune"|*"branch -d "*) exit 0 ;;
  *"rev-parse --absolute-git-dir") printf '%s\n' "$FIXTURE_REPO/.git"; exit 0 ;;
  *"log "*) exit 0 ;;
  *"symbolic-ref "*) printf 'spec-fixture\n'; exit 0 ;;
  *) exit 0 ;;
esac
SH
  chmod +x "$FAKE_BIN/git"
  export PATH="$FAKE_BIN:$PATH"
  export PROJECT_ROOT="$FIXTURE_REPO"
}

@test "nidos remove conserva nido si status git falla" {
  mkdir -p "$NIDOS/alpha"
  echo 'alpha=agent/alpha' > "$NIDOS/.registry"
  export GIT_MODE=status-fail
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove alpha
  [ "$status" -ne 0 ]
  [ -d "$NIDOS/alpha" ]
  [ -s "$NIDOS/.registry" ]
}

@test "nidos remove retira árbol limpio publicado" {
  mkdir -p "$NIDOS/alpha"
  echo 'alpha=agent/alpha' > "$NIDOS/.registry"
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove alpha
  [ "$status" -eq 0 ]
  [ ! -e "$NIDOS/alpha" ]
  [ ! -s "$NIDOS/.registry" ]
}

@test "nidos remove conserva árbol cuando git rechaza sin force" {
  mkdir -p "$NIDOS/alpha"
  echo 'alpha=agent/alpha' > "$NIDOS/.registry"
  export GIT_MODE=remove-fail
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove alpha
  [ "$status" -ne 0 ]
  [ -d "$NIDOS/alpha" ]
}

@test "nidos remove rechaza nombres con traversal, slash o espacios sin tocar afuera" {
  mkdir -p "$NIDOS/alpha" "$CASE_DIR/outside"
  echo 'alpha=agent/alpha' > "$NIDOS/.registry"
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove ../outside
  [ "$status" -ne 0 ]
  [ -d "$CASE_DIR/outside" ]
  [ -d "$NIDOS/alpha" ]
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove 'bad/name'
  [ "$status" -ne 0 ]
  [ -d "$CASE_DIR/outside" ]
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove 'bad name'
  [ "$status" -ne 0 ]
  [ -d "$CASE_DIR/outside" ]
}

@test "cleanup stale salta un árbol si consulta status git falla" {
  local wt="$CASE_DIR/worktrees/item"
  mkdir -p "$wt"
  touch -d '3 days ago' "$wt"
  export WORKTREES_DIR="$CASE_DIR/worktrees" GIT_MODE=status-fail
  run bash "$BATS_TEST_DIRNAME/../../scripts/parallel-specs-cleanup-stale.sh" prune --confirm --threshold-hours 1
  [ "$status" -eq 0 ]
  [ -d "$wt" ]
  [[ "$output" == *"SKIP (git status failed"* ]]
}

@test "cleanup stale conserva árbol si git rechaza retirarlo" {
  local wt="$CASE_DIR/worktrees/item"
  mkdir -p "$wt"
  touch -d '3 days ago' "$wt"
  export WORKTREES_DIR="$CASE_DIR/worktrees" GIT_MODE=remove-fail
  run bash "$BATS_TEST_DIRNAME/../../scripts/parallel-specs-cleanup-stale.sh" prune --confirm --threshold-hours 1
  [ "$status" -eq 0 ]
  [ -d "$wt" ]
  [[ "$output" == *"SKIP (git refused)"* ]]
}

@test "nidos remove con nombre empty o nido nonexistent falla sin tocar el registro" {
  echo 'alpha=agent/alpha' > "$NIDOS/.registry"
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove ''
  [ "$status" -ne 0 ]
  run bash "$BATS_TEST_DIRNAME/../../scripts/nidos.sh" remove nadie
  [ "$status" -ne 0 ]
  grep -q '^alpha=agent/alpha$' "$NIDOS/.registry"
}

@test "los scripts bajo prueba declaran set -uo pipefail" {
  grep -q '^set -uo pipefail$' "$BATS_TEST_DIRNAME/../../scripts/nidos.sh"
  grep -q '^set -uo pipefail$' "$BATS_TEST_DIRNAME/../../scripts/parallel-specs-cleanup-stale.sh"
}
