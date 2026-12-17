#!/usr/bin/env bats
# Ref: SE-074 Slice 1 — parallel-specs-orchestrator.sh

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT="$ROOT_DIR/scripts/parallel-specs-orchestrator.sh"
  RUNS_DIR=$(mktemp -d)
  WT_DIR=$(mktemp -d)
  SPECS_TMP=$(mktemp -d)
  export PARALLEL_RUNS_DIR="$RUNS_DIR"
  export WORKTREES_DIR="$WT_DIR"
  export SPECS_DIR="$SPECS_TMP"
  export SPEC_BUDGET_DETERMINISTIC=1
}

teardown() {
  rm -rf "$RUNS_DIR" "$WT_DIR" "$SPECS_TMP"
}

# Helper: create a fake spec file with given effort
make_spec() {
  local id="$1" effort="$2"
  cat > "$SPECS_TMP/${id}-fake.md" <<SPEC
---
id: ${id}
title: ${id}
status: APPROVED
effort: ${effort} 4h
---

# ${id} fake spec
SPEC
}

@test "orchestrator: prints usage when no args" {
  run bash "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage"* ]]
}

@test "orchestrator: rejects unknown option" {
  run bash "$SCRIPT" --bogus
  [ "$status" -eq 2 ]
}

@test "orchestrator: errors on spec not found" {
  run bash "$SCRIPT" --dry-run SE-999
  [ "$status" -eq 1 ]
  [[ "$output" == *"spec not found"* ]]
}

@test "orchestrator: --dry-run prints plan without spawning" {
  make_spec "SE-100" "M"
  run bash "$SCRIPT" --dry-run SE-100
  [ "$status" -eq 0 ]
  [[ "$output" == *"DRY-RUN"* ]]
  [[ "$output" == *"SE-100"* ]]
  [[ "$output" == *"effort=M budget=3"* ]]
}

@test "orchestrator: --queue reads spec list from file" {
  make_spec "SE-101" "S"
  make_spec "SE-102" "L"
  local queue; queue=$(mktemp)
  printf "SE-101\n# comment line\nSE-102\n\n" > "$queue"
  run bash "$SCRIPT" --queue "$queue" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"SE-101"* ]]
  [[ "$output" == *"SE-102"* ]]
  rm -f "$queue"
}

@test "orchestrator: --queue rejects missing file" {
  run bash "$SCRIPT" --queue /nonexistent-$$.txt
  [ "$status" -eq 2 ]
}

@test "orchestrator: hard cap MAX_PARALLEL_SPECS > 5 rejected" {
  make_spec "SE-103" "S"
  MAX_PARALLEL_SPECS=10 run bash "$SCRIPT" --dry-run SE-103
  [ "$status" -eq 1 ]
  [[ "$output" == *"hard cap 5"* ]]
}

@test "orchestrator: AC-02 MAX_PARALLEL_SPECS=5 accepted at boundary" {
  make_spec "SE-104" "S"
  MAX_PARALLEL_SPECS=5 run bash "$SCRIPT" --dry-run SE-104
  [ "$status" -eq 0 ]
}

@test "orchestrator: each worktree gets unique port range (AC-03)" {
  make_spec "SE-105" "S"
  make_spec "SE-106" "S"
  run bash "$SCRIPT" --dry-run SE-105 SE-106
  [ "$status" -eq 0 ]
  # Extract port ranges
  local ports1 ports2
  ports1=$(echo "$output" | grep -oE 'ports=[0-9]+-[0-9]+' | sed -n '1p')
  ports2=$(echo "$output" | grep -oE 'ports=[0-9]+-[0-9]+' | sed -n '2p')
  [ -n "$ports1" ]
  [ -n "$ports2" ]
  [ "$ports1" != "$ports2" ]
}

@test "orchestrator: AC-05 graceful per-worker failure — one fails, others continue" {
  make_spec "SE-107" "S"
  make_spec "SE-108" "S"
  make_spec "SE-109" "S"
  SPEC_WORKER_CMD='bash -c "if [[ {spec_id} == SE-108 ]]; then exit 1; else exit 0; fi"' \
    MAX_PARALLEL_SPECS=3 \
    run bash "$SCRIPT" SE-107 SE-108 SE-109
  [ "$status" -eq 0 ]
  [[ "$output" == *"failures       : 1"* ]]
  [[ "$output" == *"workers total  : 3"* ]]
}

@test "orchestrator: AC-04 each worker gets isolated tmp dir" {
  make_spec "SE-110" "S"
  make_spec "SE-111" "S"
  SPEC_WORKER_CMD='bash -c "echo TMPDIR=$TMPDIR > $TMPDIR/marker.txt"' \
    run bash "$SCRIPT" SE-110 SE-111
  [ "$status" -eq 0 ]
  # Workers wrote markers to /tmp/savia-spec-* (tmp dirs cleaned after worker)
  # Check via session.log captured tmp_dir line
  local log110 log111
  log110="$RUNS_DIR/SE-110/session.log"
  log111="$RUNS_DIR/SE-111/session.log"
  [ -f "$log110" ]
  [ -f "$log111" ]
  local tmp110 tmp111
  tmp110=$(grep "tmp_dir" "$log110" | head -1)
  tmp111=$(grep "tmp_dir" "$log111" | head -1)
  [ "$tmp110" != "$tmp111" ]
}

@test "orchestrator: AC-06 MAX_RUNTIME_MINUTES kills slow worker" {
  make_spec "SE-112" "S"
  # 0.02m = 1.2s timeout; worker sleeps 30s and must be killed (exit 124).
  local t0=$SECONDS
  SPEC_WORKER_CMD='sleep 30' \
    MAX_RUNTIME_MINUTES=0.02 \
    run bash "$SCRIPT" SE-112
  [ "$status" -eq 0 ]
  [ $((SECONDS - t0)) -lt 20 ]
  [[ "$output" == *"failures       : 1"* ]]
  grep -q "exit_code : 124" "$RUNS_DIR/SE-112/session.log"
}

@test "orchestrator: AC-06b short worker is not affected by timeout" {
  make_spec "SE-112" "S"
  SPEC_WORKER_CMD='echo quick' \
    MAX_RUNTIME_MINUTES=1 \
    run bash "$SCRIPT" SE-112
  [ "$status" -eq 0 ]
  [[ "$output" == *"failures       : 0"* ]]
}

@test "orchestrator: DB init failure aborts worker and clears inherited DATABASE_URL" {
  make_spec "SE-120" "S"
  DATABASE_URL="postgresql://shared-db.invalid/app" \
    SPEC_DB_BACKEND=unknown \
    SPEC_WORKER_CMD='echo LEAK=$DATABASE_URL' \
    run bash "$SCRIPT" SE-120
  [ "$status" -eq 0 ]
  [[ "$output" == *"failures       : 1"* ]]
  ! grep -q "shared-db.invalid" "$RUNS_DIR/SE-120/session.log"
}

@test "orchestrator: db-sandbox output is never eval'd (no shell injection)" {
  make_spec "SE-121" "S"
  local proof="$SPECS_TMP/eval-proof"
  local sbx="$SPECS_TMP"'/$(touch '"$proof"')'
  SPEC_DB_SANDBOX_DIR="$sbx" \
    SPEC_WORKER_CMD='echo DB=$DATABASE_URL' \
    run bash "$SCRIPT" SE-121
  [ ! -e "$proof" ]
}

# Helper: real git repo + linked worktree named like the orchestrator's
make_git_worktree() {
  local name="$1"
  GREPO=$(mktemp -d)
  git -C "$GREPO" init -q -b main
  git -C "$GREPO" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  git -C "$GREPO" worktree add -q -b "agent/${name}" "$WT_DIR/${name}" main
}

@test "orchestrator: worker registers pidfile outside the worktree and removes it on exit" {
  make_spec "SE-122" "S"
  make_git_worktree "spec-SE-122-fixedts"
  PARALLEL_RUN_TS=fixedts \
  SPEC_WORKER_CMD='cp "$(git -C "$SPEC_WORKER_WORKTREE" rev-parse --absolute-git-dir)/parallel-spec-running.pid" "$SPEC_WORKER_WORKTREE/../pid.copy"' \
    run bash "$SCRIPT" SE-122
  [ "$status" -eq 0 ]
  [[ "$output" == *"failures       : 0"* ]]
  [ -s "$WT_DIR/pid.copy" ]
  [[ "$(cat "$WT_DIR/pid.copy")" =~ ^[0-9]+$ ]]
  ! ls "$GREPO/.git/worktrees/spec-SE-122-fixedts/parallel-spec-running.pid" 2>/dev/null
  rm -rf "$GREPO"
}

@test "orchestrator: pidfile never enters the worktree (git add -A leaves a clean tree)" {
  make_spec "SE-123" "S"
  make_git_worktree "spec-SE-123-fixedts"
  PARALLEL_RUN_TS=fixedts \
  SPEC_WORKER_CMD='cd "$SPEC_WORKER_WORKTREE" && echo w > work.txt && git add -A && git -c user.email=t@t -c user.name=t commit -q -m work' \
    run bash "$SCRIPT" SE-123
  [ "$status" -eq 0 ]
  run git -C "$WT_DIR/spec-SE-123-fixedts" ls-tree -r --name-only HEAD
  [[ "$output" != *"parallel-spec-running"* ]]
  run git -C "$WT_DIR/spec-SE-123-fixedts" status --porcelain
  local st="$output"
  rm -rf "$GREPO"
  [ -z "$st" ]
}

@test "orchestrator: db sandbox script not executable clears inherited DATABASE_URL" {
  make_spec "SE-124" "S"
  local fake; fake=$(mktemp -d)
  mkdir -p "$fake/scripts"
  : > "$fake/scripts/parallel-specs-db-sandbox.sh"
  chmod -x "$fake/scripts/parallel-specs-db-sandbox.sh"
  PROJECT_ROOT="$fake" \
    DATABASE_URL="postgresql://shared-db.invalid/app" \
    SPEC_WORKER_CMD='echo LEAK=$DATABASE_URL' \
    run bash "$SCRIPT" SE-124
  rm -rf "$fake"
  [ "$status" -eq 0 ]
  grep -q "LEAK=$" "$RUNS_DIR/SE-124/session.log"
  ! grep -q "shared-db.invalid" "$RUNS_DIR/SE-124/session.log"
}

@test "orchestrator: writes session.log per spec" {
  make_spec "SE-113" "M"
  SPEC_WORKER_CMD='echo worker for {spec_id}' \
    run bash "$SCRIPT" SE-113
  [ "$status" -eq 0 ]
  [ -f "$RUNS_DIR/SE-113/session.log" ]
  grep -q "spec_id   : SE-113" "$RUNS_DIR/SE-113/session.log"
  grep -q "exit_code : 0" "$RUNS_DIR/SE-113/session.log"
}

@test "orchestrator: session.log captures budget per spec effort" {
  make_spec "SE-114" "L"
  SPEC_WORKER_CMD='echo {spec_id}' \
    run bash "$SCRIPT" SE-114
  [ "$status" -eq 0 ]
  grep -q "budget    : 5" "$RUNS_DIR/SE-114/session.log"
}

@test "orchestrator: bounded concurrency — only N workers in-flight at once" {
  for id in SE-120 SE-121 SE-122 SE-123 SE-124; do make_spec "$id" "S"; done
  # Worker writes start/end timestamps; we check that at most 2 overlap in time.
  SPEC_WORKER_CMD='bash -c "
    flag=$RUNS_DIR/inflight-flag
    mkdir -p $RUNS_DIR
    f=$RUNS_DIR/inflight-{spec_id}
    touch $f
    count=$(ls $RUNS_DIR/inflight-* 2>/dev/null | wc -l)
    echo $count > $RUNS_DIR/concurrent-{spec_id}
    sleep 0.4
    rm -f $f
  "' \
    MAX_PARALLEL_SPECS=2 \
    bash "$SCRIPT" SE-120 SE-121 SE-122 SE-123 SE-124 2>&1 >/dev/null
  # No concurrent count should exceed 2
  for id in SE-120 SE-121 SE-122 SE-123 SE-124; do
    if [[ -f "$RUNS_DIR/concurrent-$id" ]]; then
      local n; n=$(cat "$RUNS_DIR/concurrent-$id")
      [ "$n" -le 2 ]
    fi
  done
}

@test "orchestrator: SPEC_WORKER_CMD placeholder substitution {spec_id}" {
  make_spec "SE-130" "M"
  SPEC_WORKER_CMD='echo "got {spec_id}"' \
    run bash "$SCRIPT" SE-130
  [ "$status" -eq 0 ]
  grep -q "got SE-130" "$RUNS_DIR/SE-130/session.log"
}

@test "orchestrator: SPEC_WORKER_CMD placeholder {budget}" {
  make_spec "SE-131" "L"
  SPEC_WORKER_CMD='echo budget={budget}' \
    run bash "$SCRIPT" SE-131
  [ "$status" -eq 0 ]
  grep -q "budget=5" "$RUNS_DIR/SE-131/session.log"
}

@test "orchestrator: SPEC_WORKER_CMD placeholder {worktree}" {
  make_spec "SE-132" "S"
  SPEC_WORKER_CMD='echo wt={worktree}' \
    run bash "$SCRIPT" SE-132
  [ "$status" -eq 0 ]
  grep -q "wt=$WT_DIR/spec-SE-132" "$RUNS_DIR/SE-132/session.log"
}

@test "orchestrator: SPEC_WORKER_CMD placeholder {ports}" {
  make_spec "SE-133" "S"
  SPEC_WORKER_CMD='echo ports={ports}' \
    run bash "$SCRIPT" SE-133
  [ "$status" -eq 0 ]
  grep -qE "ports=[0-9]+-[0-9]+" "$RUNS_DIR/SE-133/session.log"
}

@test "edge: empty queue file exits 2 with no-specs error" {
  local queue; queue=$(mktemp)
  echo "# only comments" > "$queue"
  run bash "$SCRIPT" --queue "$queue"
  [ "$status" -eq 2 ]
  rm -f "$queue"
}

@test "spec ref: SE-074 cited in script header" {
  grep -q "SE-074" "$SCRIPT"
}

@test "safety: parallel-specs-orchestrator.sh has set -uo pipefail" {
  grep -q 'set -[uo]*o pipefail' "$SCRIPT"
}

@test "spec ref: docs/rules/domain/parallel-spec-execution.md referenced" {
  grep -q "parallel-spec-execution.md" "$SCRIPT"
}

# ── Regression tests for fixes 2026-04-26 ─────────────────────────────────────

@test "regression: --queue strips inline comments and trailing whitespace" {
  # Bug: ${line## } only removed one space; "TEST-A  # inline" left "TEST-A " (trailing space)
  # so locate_spec built "TEST-A *.md" and find returned nothing.
  make_spec "SE-140" "S"
  make_spec "SE-141" "M"
  local queue; queue=$(mktemp)
  printf "SE-140  # inline comment with two spaces before\n  SE-141  \t  \n" > "$queue"
  run bash "$SCRIPT" --queue "$queue" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"SE-140"* ]]
  [[ "$output" == *"SE-141"* ]]
  [[ "$output" != *"spec not found"* ]]
  rm -f "$queue"
}

@test "regression: lowercase effort tier in spec frontmatter is recognised" {
  # Bug: grep -oE '^[SML]' was case-sensitive; lowercase 'l 14h' fell through to default 'M'
  # making large specs receive a medium budget.
  make_spec "SE-142" "l"   # lowercase L
  run bash "$SCRIPT" --dry-run SE-142
  [ "$status" -eq 0 ]
  [[ "$output" == *"effort=L budget=5"* ]]
}

@test "regression: mixed-case effort tiers normalised to upper" {
  make_spec "SE-143" "s"
  make_spec "SE-144" "m"
  run bash "$SCRIPT" --dry-run SE-143 SE-144
  [ "$status" -eq 0 ]
  [[ "$output" == *"effort=S budget=2"* ]]
  [[ "$output" == *"effort=M budget=3"* ]]
}

@test "regression: plan ports match spawn ports for every spec" {
  # Bug: the plan loop and spawn_worker each computed their own date(1) timestamp
  # in different formats, so allocate_ports hashed two different worktree names
  # and the "Plan per spec" line printed ports that were never used. Now both
  # read from a single pre-computed SPEC_PORTS map keyed by spec_id.
  make_spec "SE-145" "S"
  make_spec "SE-146" "M"
  make_spec "SE-147" "L"
  MAX_RUNTIME_MINUTES=1 SPEC_WORKER_CMD='bash -c "echo OK-{spec_id}"' \
    run bash "$SCRIPT" SE-145 SE-146 SE-147
  [ "$status" -eq 0 ]
  for spec in SE-145 SE-146 SE-147; do
    plan_ports=$(echo "$output" | awk -v s="$spec" '$1==s { for(i=2;i<=NF;i++) if ($i ~ /^ports=/) print $i }' | head -1)
    spawn_ports=$(echo "$output" | awk -v s="$spec" '$1=="spawned" && $2==s { for(i=3;i<=NF;i++) if ($i ~ /^ports=/) print $i }' | head -1)
    [ -n "$plan_ports" ]
    [ -n "$spawn_ports" ]
    [ "$plan_ports" = "$spawn_ports" ]
  done
}

@test "regression: plan run-timestamp line is printed" {
  # Sanity: plan summary now exposes the single RUN_TS used across spawn,
  # so users can correlate plan output with the worktree dirs on disk.
  make_spec "SE-148" "M"
  run bash "$SCRIPT" --dry-run SE-148
  [ "$status" -eq 0 ]
  [[ "$output" == *"run timestamp"* ]]
}

# ── Barrido de interpolación 2026-11-27: el id de spec no se ejecuta ─────────

@test "seguridad: un id de spec con \$() en el nombre del fichero no ejecuta órdenes" {
  printf -- '---\neffort: S 1h\n---\n' > "$SPECS_TMP/SE-9\$(touch PWNED).md"
  cd "$BATS_TEST_TMPDIR"
  SPEC_WORKER_CMD='true {spec_id}' run bash "$SCRIPT" 'SE-9$(touch PWNED)'
  [ ! -e "$BATS_TEST_TMPDIR/PWNED" ]
}

@test "seguridad: el worker recibe el id de spec literal como un solo argumento" {
  printf -- '---\neffort: S 1h\n---\n' > "$SPECS_TMP/SE-9 a;b.md"
  cd "$BATS_TEST_TMPDIR"
  SPEC_WORKER_CMD="printf '%s\n' {spec_id} > $BATS_TEST_TMPDIR/got" run bash "$SCRIPT" 'SE-9 a;b'
  [ "$(cat "$BATS_TEST_TMPDIR/got")" = 'SE-9 a;b' ]
}

# ── Revisión 2026-11-28: plantillas que entrecomillan {spec_id} ───────────────
# %q emite $'…' ante un tabulador; dentro de "…" eso deja $(…) vivo.

@test "seguridad: id con tabulador y \$() dentro de \"{spec_id}\" no ejecuta y llega literal" {
  local id
  id=$(printf 'SE-9\tx$(touch PWNED_DQ)')
  printf -- '---\neffort: S 1h\n---\n' > "$SPECS_TMP/$id.md"
  cd "$BATS_TEST_TMPDIR"
  SPEC_WORKER_CMD="printf '%s' \"got {spec_id}\" > $BATS_TEST_TMPDIR/got" run bash "$SCRIPT" "$id"
  [ ! -e "$BATS_TEST_TMPDIR/PWNED_DQ" ]
  [ "$(cat "$BATS_TEST_TMPDIR/got")" = "got $id" ]
}

@test "seguridad: id con tabulador y \$() dentro de '{spec_id}' no ejecuta y llega literal" {
  local id
  id=$(printf 'SE-9\tx$(touch PWNED_SQ)')
  printf -- '---\neffort: S 1h\n---\n' > "$SPECS_TMP/$id.md"
  cd "$BATS_TEST_TMPDIR"
  SPEC_WORKER_CMD="printf '%s' '{spec_id}' > $BATS_TEST_TMPDIR/got" run bash "$SCRIPT" "$id"
  [ ! -e "$BATS_TEST_TMPDIR/PWNED_SQ" ]
  [ "$(cat "$BATS_TEST_TMPDIR/got")" = "$id" ]
}

@test "orchestrator: SPEC_WORKER_CMD sin {worktree} arranca el worker (recibe SPEC_WORKER_WORKTREE por entorno)" {
  make_spec "SE-190" "S"
  SPEC_WORKER_CMD='bash -c "test -n \"\$SPEC_WORKER_WORKTREE\""' \
    run timeout 30 bash "$SCRIPT" SE-190
  [ "$status" -eq 0 ]
  [[ "$output" == *"workers total  : 1"* ]]
  [[ "$output" == *"failures       : 0"* ]]
}
