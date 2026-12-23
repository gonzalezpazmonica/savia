#!/usr/bin/env bats
# Ref: docs/rules/domain/nidos-protocol.md, docs/rules/domain/parallel-spec-execution.md
# Un fallo de git no es "no hay trabajo pendiente", y dos ejecuciones no
# comparten worktree. Todo ocurre en repos temporales.

setup() {
  ROOT_REAL="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  NIDOS="$ROOT_REAL/scripts/nidos.sh"
  CLEANUP="$ROOT_REAL/scripts/parallel-specs-cleanup-stale.sh"
  ORCH="$ROOT_REAL/scripts/parallel-specs-orchestrator.sh"

  BASE=$(mktemp -d)
  export HOME="$BASE/home"
  export GIT_CONFIG_NOSYSTEM=1
  unset XDG_CONFIG_HOME
  REPO="$BASE/repo"
  mkdir -p "$HOME" "$REPO" "$BASE/bin"
  git -C "$REPO" init -q -b main
  git -C "$REPO" config user.email t@t
  git -C "$REPO" config user.name t
  echo r > "$REPO/README.md"
  git -C "$REPO" add README.md
  git -C "$REPO" commit -q -m init
  REAL_GIT="$(command -v git)"
  export REAL_GIT
}

teardown() {
  cd /
  rm -rf "$BASE"
}

# git que falla cuando los argumentos casan con $FAIL_GIT (patrón de case).
install_failing_git() {
  cat > "$BASE/bin/git" <<'SHIM'
#!/usr/bin/env bash
case " $* " in
  *$FAIL_GIT*) echo "fatal: fallo inyectado" >&2; exit 128 ;;
esac
exec "$REAL_GIT" "$@"
SHIM
  chmod +x "$BASE/bin/git"
}

# ── nidos remove ────────────────────────────────────────────────────────────

make_nido() {
  cd "$REPO"
  bash "$NIDOS" create "$1" >/dev/null
  NIDO="$HOME/.savia/nidos/$1"
  [ -d "$NIDO" ]
}

corrupt_index() {
  local gitdir
  gitdir=$(git -C "$1" rev-parse --absolute-git-dir)
  echo basura > "$gitdir/index"
}

@test "nidos remove: con el índice roto no borra el trabajo sin guardar" {
  make_nido roto
  echo trabajo > "$NIDO/sin-guardar.txt"
  corrupt_index "$NIDO"
  run bash "$NIDOS" remove roto
  [ "$status" -ne 0 ]
  [ -f "$NIDO/sin-guardar.txt" ]
  [[ "$output" == *"git status"* ]]
  grep -q '^roto=' "$HOME/.savia/nidos/.registry"
}

@test "nidos remove: si 'git status' falla no retira nada aunque git aceptara" {
  make_nido opaco
  install_failing_git
  FAIL_GIT=' status ' PATH="$BASE/bin:$PATH" run bash "$NIDOS" remove opaco
  [ "$status" -ne 0 ]
  [ -d "$NIDO" ]
  [[ "$output" == *"git status"* ]]
}

@test "nidos remove: si git rechaza la retirada no recurre a borrar el árbol" {
  make_nido fijado
  git -C "$REPO" worktree lock "$NIDO"
  run bash "$NIDOS" remove fijado
  [ "$status" -ne 0 ]
  [ -d "$NIDO" ]
  [[ "$output" == *"worktree remove"* ]]
  grep -q '^fijado=' "$HOME/.savia/nidos/.registry"
}

@test "nidos remove: un nido limpio se sigue retirando" {
  make_nido limpio
  run bash "$NIDOS" remove limpio
  [ "$status" -eq 0 ]
  [ ! -d "$NIDO" ]
  ! grep -q '^limpio=' "$HOME/.savia/nidos/.registry"
}

# ── cleanup-stale ───────────────────────────────────────────────────────────

make_stale_wt() {
  export PROJECT_ROOT="$REPO" WORKTREES_DIR="$REPO/.claude/worktrees" MAIN_BRANCH=main
  WT="$WORKTREES_DIR/$1"
  mkdir -p "$WORKTREES_DIR"
  git -C "$REPO" worktree add -q -b "agent/$1" "$WT" main
  touch -d "48 hours ago" "$WT"
}

commit_in_wt() {
  echo mas > "$WT/extra.txt"
  git -C "$WT" add extra.txt
  git -C "$WT" commit -q -m extra
  touch -d "48 hours ago" "$WT"
}

@test "cleanup: si 'git status' falla no borra los cambios sin guardar" {
  make_stale_wt roto
  echo trabajo > "$WT/sin-guardar.txt"
  corrupt_index "$WT"
  touch -d "48 hours ago" "$WT"
  run bash "$CLEANUP" prune --confirm
  [ -f "$WT/sin-guardar.txt" ]
  [[ "$output" == *"git status failed"* ]]
}

@test "cleanup: si 'git log main..HEAD' falla no borra los commits" {
  make_stale_wt commits
  commit_in_wt
  MAIN_BRANCH=no-existe run bash "$CLEANUP" prune --confirm
  [ -d "$WT" ]
  git -C "$REPO" rev-parse --verify -q agent/commits
  [[ "$output" == *"git log no-existe..HEAD failed"* ]]
}

@test "cleanup: si 'git log upstream..HEAD' falla no borra el worktree" {
  make_stale_wt subida
  commit_in_wt
  git -C "$REPO" branch espejo main
  git -C "$WT" branch -q --set-upstream-to=espejo
  install_failing_git
  FAIL_GIT=' espejo..HEAD' PATH="$BASE/bin:$PATH" run bash "$CLEANUP" prune --confirm
  [ -d "$WT" ]
  [[ "$output" == *"git log espejo..HEAD failed"* ]]
}

@test "cleanup: si 'git rev-parse' del git dir falla no borra el worktree" {
  make_stale_wt sin-gitdir
  install_failing_git
  FAIL_GIT=' --absolute-git-dir ' PATH="$BASE/bin:$PATH" run bash "$CLEANUP" prune --confirm
  [ -d "$WT" ]
  [[ "$output" == *"git rev-parse --absolute-git-dir failed"* ]]
}

# ── orchestrator: reserva del worktree ──────────────────────────────────────

setup_orch() {
  export PARALLEL_RUNS_DIR="$BASE/runs" WORKTREES_DIR="$BASE/wt"
  export SPECS_DIR="$BASE/specs" SPEC_BUDGET_DETERMINISTIC=1
  export PROJECT_ROOT="$ROOT_REAL" SPEC_DB_SANDBOX_DIR="$BASE/db"
  export GATE="$BASE/gate" STARTED="$BASE/started"
  mkdir -p "$SPECS_DIR" "$STARTED"
  printf -- '---\neffort: S 1h\n---\n' > "$SPECS_DIR/SE-200-fake.md"
  # Cada worker deja una marca y espera a que el test abra la puerta.
  export SPEC_WORKER_CMD='touch "$STARTED/$$"; for _ in $(seq 100); do [ -e "$GATE" ] && break; sleep 0.1; done'
}

wait_first_worker() {
  for _ in $(seq 100); do
    [ -n "$(ls -A "$STARTED")" ] && return 0
    sleep 0.1
  done
  return 1
}

assert_second_refused() {
  bash "$ORCH" SE-200 > "$BASE/first.log" 2>&1 3>&- &
  local first=$!
  wait_first_worker
  ( sleep 2; touch "$GATE" ) 3>&- &
  run bash "$ORCH" SE-200
  touch "$GATE"
  wait "$first"
  [ "$status" -eq 1 ]
  [[ "$output" == *"already reserved"* ]]
  [ "$(ls -A "$STARTED" | wc -l)" -eq 1 ]
  grep -q "failures       : 0" "$BASE/first.log"
}

@test "orchestrator: mismo PARALLEL_RUN_TS, el segundo no comparte worktree" {
  setup_orch
  export PARALLEL_RUN_TS=compartido
  assert_second_refused
}

@test "orchestrator: mismo segundo de reloj, el segundo no comparte worktree" {
  setup_orch
  unset PARALLEL_RUN_TS
  cat > "$BASE/bin/date" <<'SHIM'
#!/usr/bin/env bash
[[ "$*" == "-u +%Y%m%d-%H%M%S" ]] && { echo 20260101-000000; exit 0; }
exec /usr/bin/date "$@"
SHIM
  chmod +x "$BASE/bin/date"
  PATH="$BASE/bin:$PATH" assert_second_refused
}

@test "orchestrator: de ocho arranques simultáneos solo uno lanza worker" {
  setup_orch
  export PARALLEL_RUN_TS=estampida
  local pids=() i rc winner="" refused=0
  for i in $(seq 8); do
    bash "$ORCH" SE-200 > "$BASE/run-$i.log" 2>&1 3>&- &
    pids+=("$!")
  done
  sleep 3
  touch "$GATE"
  # Cada estado se recoge por separado: el que gana sale 0, los demás 1.
  for i in $(seq 8); do
    rc=0
    wait "${pids[i - 1]}" || rc=$?
    case "$rc" in
      0) [ -z "$winner" ]; winner="$BASE/run-$i.log" ;;
      1) grep -q 'already reserved' "$BASE/run-$i.log"; refused=$((refused + 1)) ;;
      *) echo "arranque $i: estado $rc" >&2; return 1 ;;
    esac
  done
  [ -n "$winner" ]
  [ "$refused" -eq 7 ]
  [ "$(ls -A "$STARTED" | wc -l)" -eq 1 ]
  grep -q "failures       : 0" "$winner"
}

@test "orchestrator: la reserva se libera y el mismo nombre vale en otra ejecución" {
  setup_orch
  export PARALLEL_RUN_TS=repetido
  touch "$GATE"
  run bash "$ORCH" SE-200
  [ "$status" -eq 0 ]
  run bash "$ORCH" SE-200
  [ "$status" -eq 0 ]
  [[ "$output" == *"failures       : 0"* ]]
}

@test "orchestrator: un id repetido en la misma ejecución no comparte worktree" {
  setup_orch
  touch "$GATE"
  run bash "$ORCH" SE-200 SE-200
  [ "$status" -eq 1 ]
  [[ "$output" == *"already reserved"* ]]
  [ -z "$(ls -A "$STARTED")" ]
}
