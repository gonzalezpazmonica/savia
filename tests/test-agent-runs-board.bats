#!/usr/bin/env bats
# Ref: docs/specs/SE-349-agent-runs-ledger.spec.md — skill agent-runs-board (SE-376)
#
# Comportamiento del CLI scripts/savia-runs.sh que documenta la skill: registro, columnas
# derivadas, guardrail de finish y, sobre todo, que varios runs autónomos escribiendo a la vez
# no se pisen (cada orden que modifica el ledger lo hace bajo cerrojo exclusivo).

SCRIPT="scripts/savia-runs.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPDIR="$(mktemp -d)"
  export SAVIA_RUNS_LEDGER="$TMPDIR/data/agent-runs-ledger.jsonl"
  CLI="$REPO_ROOT/$SCRIPT"
}

teardown() {
  rm -rf "$TMPDIR"
}

start_run() {
  bash "$CLI" start overnight dev "${1:-tarea}" --project p --branch agent/x
}

column_of() {
  bash "$CLI" list --json | python3 -c "import json,sys; print({r['run_id']:r['derived_status'] for r in json.load(sys.stdin)}[sys.argv[1]])" "$1"
}

@test "target has safety flags" {
  grep -q "set -uo pipefail" "$REPO_ROOT/$SCRIPT"
}

@test "start registers a run and prints its run_id" {
  R=$(start_run)
  [[ "$R" =~ ^[0-9a-f-]{8,}$ ]]
  [ "$(wc -l < "$SAVIA_RUNS_LEDGER")" -eq 1 ]
  run bash "$CLI" show "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"agent/x"* ]]
}

@test "derived column follows the facts: working, ci failure, review, merged" {
  R=$(start_run)
  bash "$CLI" state "$R" active >/dev/null
  [ "$(column_of "$R")" = "working" ]
  bash "$CLI" pr "$R" 12 --state draft --ci failing >/dev/null
  [ "$(column_of "$R")" = "ci_failed" ]
  bash "$CLI" pr "$R" 12 --state open --ci passing --review changes_requested >/dev/null
  [ "$(column_of "$R")" = "changes_requested" ]
  bash "$CLI" pr "$R" 12 --state merged --ci passing --review approved >/dev/null
  [ "$(column_of "$R")" = "merged" ]
}

@test "finish is blocked while the run owns a live PR" {
  R=$(start_run)
  bash "$CLI" pr "$R" 7 --state draft >/dev/null
  run bash "$CLI" finish "$R"
  [ "$status" -ne 0 ]
  [[ "$output" == *"BLOCKED"* ]]
  python3 -c "import json,sys; r=json.loads(open(sys.argv[1]).readline()); assert r['is_terminated'] is False" "$SAVIA_RUNS_LEDGER"
}

@test "finish succeeds after the PR is resolved or disowned, without --force" {
  R=$(start_run)
  bash "$CLI" pr "$R" 7 --state draft >/dev/null
  bash "$CLI" pr "$R" clear >/dev/null
  run bash "$CLI" finish "$R"
  [ "$status" -eq 0 ]
  [ "$(column_of "$R")" = "terminated" ]
}

@test "invalid mode, state and pr values are rejected without touching the ledger" {
  R=$(start_run)
  before=$(sha256sum "$SAVIA_RUNS_LEDGER")
  run bash "$CLI" start badmode a t
  [ "$status" -ne 0 ]
  run bash "$CLI" state "$R" bogus
  [ "$status" -ne 0 ]
  run bash "$CLI" pr "$R" 12 --ci green
  [ "$status" -ne 0 ]
  run bash "$CLI" pr "$R" doce
  [ "$status" -ne 0 ]
  [ "$(sha256sum "$SAVIA_RUNS_LEDGER")" = "$before" ]
}

@test "concurrent updates to different runs are all kept (no lost update)" {
  for i in $(seq 1 12); do start_run "t$i" >/dev/null; done
  i=0
  for R in $(python3 -c "import json,sys; [print(json.loads(l)['run_id']) for l in open(sys.argv[1])]" "$SAVIA_RUNS_LEDGER"); do
    i=$((i+1)); bash "$CLI" pr "$R" "$i" --state open >/dev/null &
  done
  wait
  [ "$(wc -l < "$SAVIA_RUNS_LEDGER")" -eq 12 ]
  [ "$(python3 -c "import json,sys; print(sum(1 for l in open(sys.argv[1]) if json.loads(l)['pr']))" "$SAVIA_RUNS_LEDGER")" -eq 12 ]
}

@test "concurrent pr and state on the same run keep both facts" {
  R=$(start_run)
  for _ in $(seq 1 6); do
    bash "$CLI" pr "$R" 33 --state open --ci passing >/dev/null &
    bash "$CLI" state "$R" waiting_input >/dev/null &
  done
  wait
  python3 -c "
import json,sys
r=json.loads(open(sys.argv[1]).readline())
assert r['pr'] and r['pr']['number']==33, r
assert r['activity_state']=='waiting_input', r
" "$SAVIA_RUNS_LEDGER"
}

@test "a start racing with updates never drops a record" {
  for i in $(seq 1 6); do start_run "base$i" >/dev/null; done
  for R in $(python3 -c "import json,sys; [print(json.loads(l)['run_id']) for l in open(sys.argv[1])]" "$SAVIA_RUNS_LEDGER"); do
    bash "$CLI" state "$R" active >/dev/null &
    start_run "nuevo" >/dev/null &
  done
  wait
  [ "$(wc -l < "$SAVIA_RUNS_LEDGER")" -eq 12 ]
}

@test "ledger rewrite works with an unusable TMPDIR and leaves no temp files" {
  R=$(start_run)
  run env TMPDIR=/nonexistent/savia-runs bash "$CLI" state "$R" active
  [ "$status" -eq 0 ]
  [ "$(column_of "$R")" = "working" ]
  ls "$TMPDIR/data" | grep -vqE '^agent-runs-ledger\.jsonl(\.lock)?$' && return 1
  true
}

@test "edge: status --json with no ledger and with an empty ledger lists every column empty" {
  check_empty() {
    python3 -c "
import json,sys
d=json.loads(sys.argv[1])
cols=['working','needs_input','ci_failed','changes_requested','merge_conflict','draft',
      'review_pending','pr_open','approved','merged','terminated','idle']
assert sorted(d['columns'])==sorted(cols), d['columns']
assert all(v==[] for v in d['columns'].values()), d['columns']
assert d['runs']==[], d['runs']
" "$1"
  }
  run bash "$CLI" status --json
  [ "$status" -eq 0 ]
  [ ! -e "$SAVIA_RUNS_LEDGER" ]
  check_empty "$output"
  bash "$CLI" init >/dev/null
  run bash "$CLI" status --json
  [ "$status" -eq 0 ]
  check_empty "$output"
}

@test "merged PR on a live run is DONE in list, status, status --json and show" {
  R=$(start_run)
  bash "$CLI" state "$R" active >/dev/null
  bash "$CLI" pr "$R" 40 --state merged --ci passing --review approved --mergeable true >/dev/null
  [ "$(column_of "$R")" = "merged" ]
  run bash "$CLI" status --json
  [ "$status" -eq 0 ]
  python3 -c "
import json,sys
d=json.loads(sys.argv[1]); R=sys.argv[2]
assert d['columns']['merged']==[R], d['columns']
assert d['columns']['approved']==[], d['columns']
assert d['runs'][0]['derived_status']=='merged', d['runs'][0]
" "$output" "$R"
  run bash "$CLI" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"REVIEW APPROVED (0)"* ]]
  [[ "$output" == *"DONE (1)"* ]]
  run bash "$CLI" show "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"derived_status : merged"* ]]
  [[ "$output" == *"trace          : pr.state=merged"* ]]
}

@test "capture-cost without SAVIA_RUN_ID is a no-op: no ledger, no lock file" {
  run bash -c "echo '{}' | env -u SAVIA_RUN_ID bash '$CLI' capture-cost"
  [ "$status" -eq 0 ]
  [ ! -e "$TMPDIR/data" ]
}

@test "capture-cost under a held lock gives up quickly with exit 0 and a stderr warning" {
  R=$(start_run)
  tr="$TMPDIR/sub.jsonl"
  echo '{"message":{"model":"m","usage":{"input_tokens":5,"output_tokens":2}}}' > "$tr"
  flock "$SAVIA_RUNS_LEDGER.lock" sleep 9 &
  holder=$!
  for _ in $(seq 1 50); do flock -n "$SAVIA_RUNS_LEDGER.lock" true || break; sleep 0.1; done
  t0=$(date +%s)
  run bash -c "echo '{\"agent_transcript_path\":\"$tr\",\"agent_type\":\"x\"}' | SAVIA_RUN_ID='$R' bash '$CLI' capture-cost 2>&1"
  t1=$(date +%s)
  wait "$holder"
  [ "$status" -eq 0 ]
  [ $((t1 - t0)) -lt 8 ]
  [[ "$output" == *"lock"* ]]
  python3 -c "import json,sys; r=json.loads(open(sys.argv[1]).readline()); assert not r.get('cost'), r" "$SAVIA_RUNS_LEDGER"
}

@test "mkdir fallback: concurrent updates are all kept and the lockdir is released" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  for i in $(seq 1 8); do start_run "t$i" >/dev/null; done
  i=0
  for R in $(python3 -c "import json,sys; [print(json.loads(l)['run_id']) for l in open(sys.argv[1])]" "$SAVIA_RUNS_LEDGER"); do
    i=$((i+1)); bash "$CLI" pr "$R" "$i" --state open >/dev/null &
  done
  wait
  [ "$(python3 -c "import json,sys; print(sum(1 for l in open(sys.argv[1]) if json.loads(l)['pr']))" "$SAVIA_RUNS_LEDGER")" -eq 8 ]
  [ ! -e "$SAVIA_RUNS_LEDGER.lockdir" ]
}

@test "mkdir fallback: a lock reacquired while being judged orphan is not stolen" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" GONE=999999 LIVE=$$
  mkdir "$LOCK"
  echo "$GONE" > "$LOCK/pid"
  # Intercalado fijo: entre leer el PID y comprobarlo, el dueño suelta el cerrojo,
  # termina, y otro proceso vivo lo toma.
  kill() {
    if [[ "$1" == "-0" && "$2" == "$GONE" ]]; then
      echo "$LIVE" > "$LOCK/pid"
      return 1
    fi
    builtin kill "$@"
  }
  export -f kill
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" pr "$R" 7 --state open
  unset -f kill
  [ "$status" -ne 0 ]
  [ "$(cat "$LOCK/pid")" = "$LIVE" ]
}

@test "mkdir fallback: a lock reacquired while judged under the guard is not stolen" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" GONE=999999 LIVE=$$ SEEN="$TMPDIR/seen"
  mkdir "$LOCK"
  echo "$GONE" > "$LOCK/pid"
  # El cambio de dueño cae en el segundo juicio: quien toma un cerrojo libre no pide el candado.
  kill() {
    if [[ "$1" == "-0" && "$2" == "$GONE" ]]; then
      [[ -e "$SEEN" ]] && echo "$LIVE" > "$LOCK/pid"
      : > "$SEEN"
      return 1
    fi
    builtin kill "$@"
  }
  export -f kill
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" pr "$R" 7 --state open
  unset -f kill
  [ "$status" -ne 0 ]
  [ "$(cat "$LOCK/pid")" = "$LIVE" ]
}

@test "mkdir fallback: a non-exclusive mkdir does not give a second process the lock" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir"
  mkdir "$LOCK"
  echo "$$" > "$LOCK/pid"
  # uutils mkdir puede dar éxito a dos a la vez: se fija ese resultado para el cerrojo.
  mkdir() {
    if [[ "$1" == "$LOCK" ]]; then command mkdir -p "$@"; else command mkdir "$@"; fi
  }
  export -f mkdir
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" pr "$R" 7 --state open
  unset -f mkdir
  [ "$status" -ne 0 ]
  [ "$(cat "$LOCK/pid")" = "$$" ]
}

@test "mkdir fallback: only one process at a time may break an orphan lock" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" CLI R RIVAL="$TMPDIR/rival"
  mkdir "$LOCK"
  echo 999999 > "$LOCK/pid"
  # Intercalado fijo: el primero ya ha decidido romper y, antes de hacerlo, llega un rival.
  mv() {
    if [[ "$1" == "$LOCK" ]]; then
      unset -f mv
      SAVIA_RUNS_LOCK_WAIT=0 bash "$CLI" pr "$R" 8 --state open >/dev/null 2>&1
      echo "$?" > "$RIVAL"
    fi
    command mv "$@"
  }
  export -f mv
  SAVIA_RUNS_LOCK_WAIT=3 run bash "$CLI" pr "$R" 7 --state open
  unset -f mv
  [ "$status" -eq 0 ]
  [ "$(cat "$RIVAL")" -ne 0 ]
  [ ! -e "$LOCK" ]
}

@test "mkdir fallback: an orphan is judged again once the breaking guard is held" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" LIVE=$$
  mkdir "$LOCK"
  echo 999999 > "$LOCK/pid"
  # Mientras se pide el candado, otro rompe el huérfano y un proceso vivo toma el cerrojo.
  python3() {
    [[ "$*" == *fcntl* ]] && echo "$LIVE" > "$LOCK/pid"
    command python3 "$@"
  }
  export -f python3
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" pr "$R" 7 --state open
  unset -f python3
  [ "$status" -ne 0 ]
  [ "$(cat "$LOCK/pid")" = "$LIVE" ]
}

@test "mkdir fallback: the breaking guard is exclusive and dies with its holder" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  L="$SAVIA_RUNS_LEDGER.lockdir"
  mkdir "$L"
  echo 999999 > "$L/pid"
  python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX)
open(sys.argv[2], "w").close(); time.sleep(60)' "$L.guard" "$TMPDIR/held" 3>&- &
  holder=$!
  for _ in $(seq 1 100); do [ -e "$TMPDIR/held" ] && break; sleep 0.1; done
  [ -e "$TMPDIR/held" ]
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" state "$R" active
  held_status=$status
  kill -9 "$holder"
  wait "$holder" || true
  [ "$held_status" -ne 0 ]
  SAVIA_RUNS_LOCK_WAIT=3 run bash "$CLI" state "$R" active
  [ "$status" -eq 0 ]
  [ ! -e "$L" ]
}

@test "mkdir fallback: an ownerless orphan claimed between judgment and rename is not stolen" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" CLI R RIVAL="$TMPDIR/rival"
  mkdir "$LOCK"
  touch -d '5 minutes ago' "$LOCK"
  # Con el huérfano ya juzgado y antes del rename, un rival intenta una adquisición normal
  # con el mkdir no exclusivo de uutils (el directorio existe y aún no tiene dueño).
  mv() {
    if [[ "$1" == "$LOCK" ]]; then
      unset -f mv
      mkdir() {
        if [[ "$1" == "$LOCK" ]]; then command mkdir -p "$@"; else command mkdir "$@"; fi
      }
      export -f mkdir
      SAVIA_RUNS_LOCK_WAIT=0 bash "$CLI" pr "$R" 8 --state open >/dev/null 2>&1
      echo "$?" > "$RIVAL"
      unset -f mkdir
    fi
    command mv "$@"
  }
  export -f mv
  SAVIA_RUNS_LOCK_WAIT=3 run bash "$CLI" pr "$R" 7 --state open
  unset -f mv
  [ "$status" -eq 0 ]
  [ "$(cat "$RIVAL")" -ne 0 ]
}

@test "mkdir fallback: a free lock is not taken while the guard is held" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  L="$SAVIA_RUNS_LEDGER.lockdir"
  python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX)
open(sys.argv[2], "w").close(); time.sleep(60)' "$L.guard" "$TMPDIR/held" 3>&- &
  holder=$!
  for _ in $(seq 1 100); do [ -e "$TMPDIR/held" ] && break; sleep 0.1; done
  [ -e "$TMPDIR/held" ]
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" state "$R" active
  kill -9 "$holder"
  wait "$holder" || true
  [ "$status" -ne 0 ]
  [ "$(column_of "$R")" = "idle" ]
}

@test "mkdir fallback: release leaves a lock that now belongs to another process" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" LIVE=$$
  # Dentro de la sección crítica el cerrojo cambia de dueño.
  python3() {
    [[ "$*" != *fcntl* && -e "$LOCK/pid" ]] && echo "$LIVE" > "$LOCK/pid"
    command python3 "$@"
  }
  export -f python3
  run bash "$CLI" state "$R" active
  unset -f python3
  [ "$status" -eq 0 ]
  [ "$(cat "$LOCK/pid")" = "$LIVE" ]
}

@test "mkdir fallback: release does not touch the lockdir while the guard is held" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  export LOCK="$SAVIA_RUNS_LEDGER.lockdir" HELD="$TMPDIR/held" HPID="$TMPDIR/hpid"
  # El candado se toma desde fuera ya dentro de la sección crítica.
  python3() {
    if [[ "$*" != *fcntl* && -e "$LOCK/pid" && ! -e "$HELD" ]]; then
      command python3 -c 'import fcntl, sys, time
f = open(sys.argv[1], "a"); fcntl.flock(f, fcntl.LOCK_EX)
open(sys.argv[2], "w").close(); time.sleep(60)' "$LOCK.guard" "$HELD" >/dev/null 2>&1 3>&- &
      echo "$!" > "$HPID"
      local i; for i in $(seq 1 100); do [[ -e "$HELD" ]] && break; sleep 0.1; done
    fi
    command python3 "$@"
  }
  export -f python3
  run bash "$CLI" state "$R" active
  unset -f python3
  kill -9 "$(cat "$HPID")"
  [ "$status" -eq 0 ]
  [ -s "$LOCK/pid" ]
}

@test "mkdir fallback: without fcntl a free lock is still taken and released" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  python3() {
    [[ "$*" == *fcntl* ]] && return 2
    command python3 "$@"
  }
  export -f python3
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" state "$R" active
  unset -f python3
  [ "$status" -eq 0 ]
  [ "$(column_of "$R")" = "working" ]
  [ ! -e "$SAVIA_RUNS_LEDGER.lockdir" ]
}

@test "mkdir fallback: without a kernel guard an orphan is left alone, with a hint" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  mkdir "$SAVIA_RUNS_LEDGER.lockdir"
  echo 999999 > "$SAVIA_RUNS_LEDGER.lockdir/pid"
  python3() {
    [[ "$*" == *fcntl* ]] && return 1
    command python3 "$@"
  }
  export -f python3
  SAVIA_RUNS_LOCK_WAIT=1 run bash "$CLI" state "$R" active
  unset -f python3
  [ "$status" -ne 0 ]
  [[ "$output" == *"$SAVIA_RUNS_LEDGER.lockdir"* ]]
  [ -d "$SAVIA_RUNS_LEDGER.lockdir" ]
}

@test "mkdir fallback: an orphan lock whose owner PID is dead is broken" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  bash -c 'exit 0' & dead=$!
  wait "$dead"
  mkdir "$SAVIA_RUNS_LEDGER.lockdir"
  echo "$dead" > "$SAVIA_RUNS_LEDGER.lockdir/pid"
  run env SAVIA_RUNS_LOCK_WAIT=3 bash "$CLI" state "$R" active
  [ "$status" -eq 0 ]
  [ "$(column_of "$R")" = "working" ]
  [ ! -e "$SAVIA_RUNS_LEDGER.lockdir" ]
}

@test "mkdir fallback: an old orphan lock without PID file is broken" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  mkdir "$SAVIA_RUNS_LEDGER.lockdir"
  touch -d '5 minutes ago' "$SAVIA_RUNS_LEDGER.lockdir"
  run env SAVIA_RUNS_LOCK_WAIT=3 bash "$CLI" state "$R" active
  [ "$status" -eq 0 ]
  [ "$(column_of "$R")" = "working" ]
}

@test "mkdir fallback: a lock held by a live process times out with a recovery hint" {
  export SAVIA_RUNS_LOCK_IMPL=mkdir
  R=$(start_run)
  mkdir "$SAVIA_RUNS_LEDGER.lockdir"
  echo "$$" > "$SAVIA_RUNS_LEDGER.lockdir/pid"
  run env SAVIA_RUNS_LOCK_WAIT=1 bash "$CLI" state "$R" active
  [ "$status" -ne 0 ]
  [[ "$output" == *"lock timeout"* ]]
  [[ "$output" == *"$SAVIA_RUNS_LEDGER.lockdir"* ]]
  [ "$(column_of "$R")" = "idle" ]
}

@test "edge: task text with quotes stays valid JSON" {
  R=$(bash "$CLI" start overnight dev 'arreglar "comillas" y \barras')
  python3 -c "import json,sys; [json.loads(l) for l in open(sys.argv[1])]" "$SAVIA_RUNS_LEDGER"
  run bash "$CLI" show "$R"
  [[ "$output" == *'comillas'* ]]
}

@test "edge: nonexistent run_id is an error for state, pr and finish" {
  run bash "$CLI" state no-existe active
  [ "$status" -ne 0 ]
  run bash "$CLI" pr no-existe 1
  [ "$status" -ne 0 ]
  run bash "$CLI" finish no-existe
  [ "$status" -ne 0 ]
}

# 144 combinaciones sintéticas: actividad(2) × estado PR(2) × CI(4) × revisión(3) × mergeable(3).
matrix_ledger() {
  mkdir -p "$TMPDIR/data"
  python3 -c '
import itertools, json, sys
with open(sys.argv[1], "w") as f:
    for act, st, ci, rv, mg in itertools.product(("active","waiting_input"), ("open","draft"),
            ("unknown","pending","passing","failing"), ("requested","changes_requested","approved"),
            ("unknown","true","false")):
        f.write(json.dumps({"schema_version":"1", "run_id":"-".join((act,st,ci,rv,mg)), "mode":"overnight",
            "agent":"dev", "task":"t", "activity_state":act, "is_terminated":False,
            "started_at":"2026-01-01T00:00:00Z",
            "pr":{"number":1, "state":st, "ci":ci, "review":rv, "mergeable":mg, "url":None}}) + "\n")
' "$SAVIA_RUNS_LEDGER"
}

# Lee la vista de stdin y comprueba la línea de factores de cada una de las 144.
CHECK_VIEW='
import sys
out = sys.stdin.read()
assert "READY TO MERGE" not in out.upper()
lines = {}
for l in out.splitlines():
    if " · CI: " in l:
        lines[l.split()[0]] = l
assert len(lines) == 144, len(lines)
CI = {"unknown":"desconocida", "pending":"pendiente", "passing":"superada", "failing":"fallida"}
MG = {"unknown":"desconocido", "true":"ninguno detectado", "false":"hay conflictos"}
both = 0
for rid, l in lines.items():
    act, st, ci, rv, mg = rid.split("-")
    f = l.split(" · ")
    assert "CI: " + CI[ci] in f, l
    assert "conflictos: " + MG[mg] in f, l
    assert "vigencia de la revisión: desconocida" in f, l
    assert "autoridad: desconocida" in f, l
    assert ("espera humana" in f) == (act == "waiting_input"), l
    both += act == "waiting_input" and ci == "failing"
assert both == 18, both
'

@test "matrix 144: status shows each pending factor and never presents unknown or pending CI as ready" {
  matrix_ledger
  run bash "$CLI" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"REVIEW APPROVED (6)"* ]]
  python3 -c "$CHECK_VIEW" <<< "$output"
}

@test "matrix 144: list table shows the same factors" {
  matrix_ledger
  run bash "$CLI" list
  [ "$status" -eq 0 ]
  python3 -c "$CHECK_VIEW" <<< "$output"
}

@test "matrix 144: JSON keeps derived states and columns, and only adds factors" {
  matrix_ledger
  run bash "$CLI" status --json
  [ "$status" -eq 0 ]
  python3 -c '
import json, sys
d = json.load(sys.stdin)
assert set(d) == {"as_of", "columns", "runs"}, sorted(d)
assert len(d["columns"]) == 12 and len(d["runs"]) == 144
assert len(d["columns"]["approved"]) == 6, d["columns"]["approved"]
src = {r["run_id"]: r for r in map(json.loads, open(sys.argv[1]))}
for r in d["runs"]:
    old = dict(r); f = old.pop("factors"); old.pop("derived_status")
    assert old == src[r["run_id"]], r
    pr = r["pr"]
    assert f == {"ci": pr["ci"],
                 "conflicts": {"true": "none", "false": "present", "unknown": "unknown"}[pr["mergeable"]],
                 "review_currency": "unknown", "authority": "unknown",
                 "human_wait": r["activity_state"] == "waiting_input"}, (r["run_id"], f)
' "$SAVIA_RUNS_LEDGER" <<< "$output"
  run bash "$CLI" list --json
  [ "$status" -eq 0 ]
  python3 -c 'import json,sys; d=json.load(sys.stdin); assert len(d)==144 and all("factors" in r for r in d)' <<< "$output"
}

@test "show reports human wait and failing CI together" {
  R=$(start_run)
  bash "$CLI" pr "$R" 5 --ci failing >/dev/null
  bash "$CLI" state "$R" waiting_input >/dev/null
  run bash "$CLI" show "$R"
  [ "$status" -eq 0 ]
  [[ "$output" == *"derived_status : needs_input"* ]]
  [[ "$output" == *"espera humana · CI: fallida"* ]]
}

# La skill es lo que leen los agentes para interpretar el tablero.
SKILL=".claude/skills/agent-runs-board/SKILL.md"

@test "skill names the approved column as the CLI does and never claims readiness" {
  run grep -i "ready to merge" "$SKILL"
  [ "$status" -eq 1 ]
  grep -q '^  savia.summary: .*/In review/Review approved/Done\.' "$SKILL"
  row=$(grep '^| REVIEW APPROVED |' "$SKILL")
  [[ "$row" == *"la revisión está aprobada"* ]]
  [[ "$row" == *"no dice nada de CI, conflictos, vigencia ni autoridad"* ]]
  [[ "$row" != *"mergeable"* ]]
}

@test "skill board section tells readers to look at the separate factors" {
  section=$(awk '/^## Lectura del board/{on=1; next} /^## /{on=0} on' "$SKILL")
  for word in '`factors`' "espera humana" "CI" "conflictos" "vigencia de la revisión" "autoridad" "desconocid"; do
    [[ "$section" == *"$word"* ]]
  done
}

@test "SE-349 amendment declares an admitted version reason" {
  run bash scripts/document-cycle-check.sh
  [ "$status" -eq 0 ]
  [[ "$output" != *"SE-349-agent-runs-ledger"* ]]
}
