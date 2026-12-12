#!/usr/bin/env bats
# Auditoría externa Codex (wave-executor, 2026-12-11): hallazgos P1 1-4 y P2 5-6.
# Todo en directorios temporales; sin red ni ~/.savia.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR"
}

# P1-1: un fallo dentro de un pipeline no puede perderse (pipefail).
@test "wave-executor: 'false | true' cuenta como fallo y se salta la dependiente" {
  cat > "$T/g.json" <<JSON
{"max_parallel":2,"tasks":[
 {"id":"a","command":"false | true","depends_on":[],"expected_files":[],"timeout_seconds":30},
 {"id":"b","command":"touch $T/ran-b","depends_on":["a"],"expected_files":[],"timeout_seconds":30}]}
JSON
  run bash "$ROOT/scripts/wave-executor.sh" "$T/g.json"
  [ "$status" -ne 0 ]
  [ ! -e "$T/ran-b" ]
  echo "$output" | jq -e '.waves[0].tasks[0].status == "failed"'
}

# P1-2: sin ejecutable timeout no se lanza nada.
@test "wave-executor: sin timeout/gtimeout aborta antes de lanzar tareas" {
  cat > "$T/g.json" <<JSON
{"tasks":[{"id":"a","command":"touch $T/ran-a","depends_on":[],"expected_files":[],"timeout_seconds":1}]}
JSON
  mkdir "$T/bin"
  for t in bash jq tr seq mktemp rm cat grep sort uniq head wc date env dirname basename touch sleep sed awk; do
    p=$(command -v "$t") && ln -s "$p" "$T/bin/$t"
  done
  PATH="$T/bin" run "$(command -v bash)" "$ROOT/scripts/wave-executor.sh" "$T/g.json"
  [ "$status" -ne 0 ]
  [ ! -e "$T/ran-a" ]
  echo "$output" | grep -qi "timeout"
}

# P1-3: directorio de agentes ilegible => código != 0.
@test "agent-depth-limit: AGENTS_DIR inexistente devuelve != 0" {
  AGENTS_DIR="$T/no-existe" run bash "$ROOT/scripts/agent-depth-limit.sh" --output "$T/graph.md"
  [ "$status" -ne 0 ]
  echo "$output" | grep -q "AGENTS_DIR"
  # No debe escribir ningún grafo (ni el temporal ni el documento versionado).
  [ ! -e "$T/graph.md" ]
  [ -z "$(git -C "$ROOT" status --porcelain -- docs/agent-invocation-graph.md)" ]
}

# P1-1 (r1): el motor no puede filtrar nounset a las tareas; pipefail sí, sin SHELLOPTS.
@test "wave-executor: tarea con variable sin definir sigue en success" {
  cat > "$T/g.json" <<JSON
{"tasks":[{"id":"a","command":"echo v=\$NOPE_UNSET_AUD2","depends_on":[],"expected_files":[],"timeout_seconds":30}]}
JSON
  run bash "$ROOT/scripts/wave-executor.sh" "$T/g.json"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.waves[0].tasks[0].status == "success"'
}

@test "wave-executor: no exporta SHELLOPTS a bash anidados" {
  cat > "$T/g.json" <<JSON
{"tasks":[{"id":"a","command":"bash -c 'false | true'","depends_on":[],"expected_files":[],"timeout_seconds":30}]}
JSON
  run bash "$ROOT/scripts/wave-executor.sh" "$T/g.json"
  [ "$status" -eq 0 ]
}

# P1-4: el id del dispatcher no puede escapar del directorio.
@test "parallel-dispatch: id con ../ se rechaza y no escribe fuera" {
  export SAVIA_DISPATCH_DIR="$T/x/dispatch"
  run bash "$ROOT/scripts/parallel-dispatch.sh" launch --id "../../esc-aud2" --cmd "true"
  [ "$status" -ne 0 ]
  [ ! -e "$T/esc-aud2.job.json" ]
  [ -z "$(find "$T" -name 'esc-aud2*' 2>/dev/null)" ]
}

# P2-5: el envoltorio de presupuesto propaga fallo y timeout.
@test "agent-time-budget: cmd que falla devuelve != 0" {
  run bash "$ROOT/scripts/agent-time-budget.sh" run --budget 10 --cmd "exit 9"
  [ "$status" -ne 0 ]
  echo "$output" | grep -q "BUDGET_STATUS: crash"
}

@test "agent-time-budget: timeout devuelve != 0" {
  run bash "$ROOT/scripts/agent-time-budget.sh" run --budget 1 --cmd "sleep 30"
  [ "$status" -ne 0 ]
  echo "$output" | grep -q "BUDGET_STATUS: timeout"
}

# P2-6: sin claude CLI el agente falla, salvo opt-in explícito.
@test "fork-agents: sin claude CLI el agente cuenta como fallido" {
  mkdir -p "$T/suf" "$T/bin"
  echo prefijo > "$T/p.txt"; echo s > "$T/suf/a.txt"; echo t > "$T/suf/b.txt"
  for t in cp mv bash cat date sha256sum awk grep sed tr mkdir wc head basename dirname printf rm sort ls cut env find tail uniq timeout wc xargs mktemp; do
    p=$(command -v "$t") && ln -sf "$p" "$T/bin/$t"
  done
  PATH="$T/bin" run "$(command -v bash)" "$ROOT/scripts/fork-agents.sh" --prefix "$T/p.txt" --suffixes "$T/suf" --output "$T/out" --parallel 1 --model sonnet
  [ "$status" -ne 0 ]
  [ -s "$T/out/metrics.jsonl" ]
  ! grep -q '"exit":0' "$T/out/metrics.jsonl"
}
