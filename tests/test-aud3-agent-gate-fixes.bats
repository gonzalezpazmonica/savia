#!/usr/bin/env bats
# tests/test-aud3-agent-gate-fixes.bats — auditoría externa agent-gate (2026-12-14)
# Cada test reproduce un hallazgo P1/P2 con la entrada exacta. Todo en tmp, sin red.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  GATE="$REPO_ROOT/scripts/agent-gate.sh"
  GUARD="$REPO_ROOT/scripts/agent-surface-guard.sh"
  RUNNER="$REPO_ROOT/scripts/agent-hook-runner.sh"
  TBUDGET="$REPO_ROOT/scripts/agent-time-budget.sh"
  LOOKUP="$REPO_ROOT/scripts/agent-budget-lookup.sh"
  T="$(mktemp -d)"
  cd "$T"
}

teardown() {
  if [[ -n "${T:-}" && "$T" == /tmp/* ]]; then rm -rf "$T"; fi
}

# ── agent-gate P1-1: fail-closed ────────────────────────────────────────────

@test "gate P1-1: gates.json truncado -> run falla (no éxito sin puertas)" {
  bash "$GATE" add --run-id r1 --name g --phase pre --cmd "true" --on-fail block
  printf '{"run_id":"r1","gates":[' > .evo/r1/gates.json
  run bash "$GATE" run --run-id r1 --branch b --phase pre
  [ "$status" -ne 0 ]
}

@test "gate P1-1: puerta sin cmd -> run falla" {
  mkdir -p .evo/r2
  echo '{"run_id":"r2","gates":[{"name":"g","phase":"pre","on_fail":"block","branch":null}]}' > .evo/r2/gates.json
  run bash "$GATE" run --run-id r2 --branch b --phase pre
  [ "$status" -ne 0 ]
}

@test "gate P1-1: on_fail desconocido -> run falla" {
  mkdir -p .evo/r3
  echo '{"run_id":"r3","gates":[{"name":"g","phase":"pre","cmd":"false","on_fail":"ignore","branch":null}]}' > .evo/r3/gates.json
  run bash "$GATE" run --run-id r3 --branch b --phase pre
  [ "$status" -ne 0 ]
}

@test "gate P1-1: add no anuncia éxito si la escritura falla" {
  [ "$(id -u)" -ne 0 ] || skip "root ignora permisos"
  bash "$GATE" add --run-id r4 --name g --phase pre --cmd "true"
  chmod 555 .evo/r4
  run bash "$GATE" add --run-id r4 --name h --phase pre --cmd "true"
  chmod 755 .evo/r4
  [ "$status" -ne 0 ]
  [[ "$output" != *"added"* ]]
}

@test "gate fail-open: si no se puede borrar el temporal, add lo dice y falla" {
  mkdir -p inject
  cat > inject/sitecustomize.py <<'PY'
import os

def _boom(*a, **k):
    raise OSError("inyectado")

os.replace = _boom
os.unlink = _boom
PY
  PYTHONPATH="$T/inject" run bash "$GATE" add --run-id r4b --name g --phase pre --cmd "true"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot write"* ]]
  [[ "$output" == *"cannot remove temp file"* ]]
  [[ "$output" != *"added"* ]]
}

# ── agent-gate P1-2: metadatos no son código ────────────────────────────────

@test "gate P1-2: nombre con apóstrofo se registra y se lista" {
  run bash "$GATE" add --run-id r5 --name "it's" --phase pre --cmd "true"
  [ "$status" -eq 0 ]
  run bash "$GATE" status --run-id r5
  [ "$status" -eq 0 ]
  [[ "$output" == *"it's"* ]]
}

@test "gate P1-2: cmd con comillas y rama con apóstrofo se conservan" {
  bash "$GATE" add --run-id r6 --name g --phase pre --cmd "echo 'a'\"b\"" --branch "x'y"
  run bash "$GATE" run --run-id r6 --branch "x'y" --phase pre
  [ "$status" -eq 0 ]
  [[ "$output" == *"GATE OK: g"* ]]
}

@test "gate P1-2: run con rama maliciosa no ejecuta código Python" {
  bash "$GATE" add --run-id r7 --name g --phase pre --cmd "true" --branch other
  run bash "$GATE" run --run-id r7 --branch "'+__import__('os').system('touch $T/pwned')+'" --phase pre
  [ ! -e "$T/pwned" ]
}

# ── agent-gate P1-3: aislamiento de cada puerta ─────────────────────────────

@test "gate P1-3: 'exit 0' en la primera puerta no salta la segunda bloqueante" {
  bash "$GATE" add --run-id r8 --name first --phase pre --cmd "exit 0"
  bash "$GATE" add --run-id r8 --name second --phase pre --cmd "false" --on-fail block
  run bash "$GATE" run --run-id r8 --branch b --phase pre
  [ "$status" -eq 1 ]
  [[ "$output" == *"GATE FAILED: second"* ]]
}

# ── agent-gate P2-1/P2-2 ────────────────────────────────────────────────────

@test "gate P2-1: run-id con ruta se rechaza" {
  mkdir -p "$T/sub"
  cd "$T/sub"
  run bash "$GATE" add --run-id "../../escape" --name g --phase pre --cmd "true"
  [ "$status" -ne 0 ]
  [ ! -e "$T/escape" ]
  [ ! -e "$T/../escape" ]
}

@test "gate P2-2: altas concurrentes conservan todas las reglas" {
  bash "$GATE" add --run-id rc --name seed --phase pre --cmd "true"
  for i in $(seq 1 12); do
    bash "$GATE" add --run-id rc --name "g$i" --phase pre --cmd "true" >/dev/null &
  done
  wait
  n="$(python3 -c 'import json;print(len(json.load(open(".evo/rc/gates.json"))["gates"]))')"
  [ "$n" -eq 13 ]
}

# ── surface-guard P1-4 / P1-5 ───────────────────────────────────────────────

_repo() {
  git init -q "$T/ws"
  git -C "$T/ws" config user.email t@t.t
  git -C "$T/ws" config user.name T
  export SAVIA_WORKSPACE_DIR="$T/ws" SAVIA_EVO_DIR="$T/ws/.evo"
}

@test "guard P1-4: fallo de git (no es repo) -> verify falla" {
  mkdir -p "$T/norepo"
  export SAVIA_WORKSPACE_DIR="$T/norepo" SAVIA_EVO_DIR="$T/norepo/.evo"
  GIT_CEILING_DIRECTORIES="$T" run bash "$GUARD" verify
  [ "$status" -ne 0 ]
}

@test "guard P1-4: surface.json con 'forbidden' de tipo inválido -> verify falla" {
  _repo
  mkdir -p "$T/ws/.evo/rx"
  echo '{"run_id":"rx","editable":["tests/"],"readonly":[],"forbidden":"nope"}' > "$T/ws/.evo/rx/surface.json"
  mkdir -p "$T/ws/tests"; echo x > "$T/ws/tests/a"; git -C "$T/ws" add tests/a
  run bash "$GUARD" verify --run-id rx
  [ "$status" -ne 0 ]
}

@test "guard P1-5: renombrado desde ruta readonly a editable se rechaza" {
  _repo
  mkdir -p "$T/ws/scripts" "$T/ws/tests"
  echo "contenido de prueba largo para similitud de renombrado" > "$T/ws/scripts/x.sh"
  git -C "$T/ws" add scripts/x.sh; git -C "$T/ws" commit -qm base
  git -C "$T/ws" mv scripts/x.sh tests/x.sh
  run bash "$GUARD" verify
  [ "$status" -ne 0 ]
  [[ "$output" == *"scripts/x.sh"* ]]
}

@test "guard P1-5: ruta con salto de línea se gestiona sin saltarse la comprobación" {
  _repo
  mkdir -p "$T/ws/scripts"
  f=$'scripts/a\nb.sh'
  echo x > "$T/ws/$f"
  git -C "$T/ws" add -- "$f"
  run bash "$GUARD" verify
  [ "$status" -ne 0 ]
}

# ── runner P1-6 / P2 ────────────────────────────────────────────────────────

_fake_cli() {  # $1 = cuerpo de la respuesta, $2 = exit code
  mkdir -p "$T/bin" "$T/proj/.opencode/agents"
  echo "agente" > "$T/proj/.opencode/agents/ag.md"
  printf '%s' "$1" > "$T/resp.txt"
  for c in opencode claude; do
    cat > "$T/bin/$c" <<EOS
#!/bin/bash
[[ "\$1" == "run" && "\$2" == "--help" ]] && exit 0
cat "$T/resp.txt"
exit ${2:-0}
EOS
    chmod +x "$T/bin/$c"
  done
}

_runner_strict() {
  PATH="$T/bin:$PATH" PROJECT_ROOT="$T/proj" SAVIA_AGENT_HOOK_FAIL_OPEN=false SAVIA_AGENT_HOOK_TIMEOUT=5 \
    bash "$RUNNER" --agent ag --event '{"tool":"Bash","input":"ls"}'
}

@test "runner P1-6: respuesta vacía con estado 0 y FAIL_OPEN=false -> exit 2" {
  _fake_cli '' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1-6: texto sin dictamen y FAIL_OPEN=false -> exit 2" {
  _fake_cli 'claro que sí, adelante' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1-6: decisión desconocida y FAIL_OPEN=false -> exit 2" {
  _fake_cli '{"decision":"maybe","reason":"x"}' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1-6: CLI con error y salida parcial permisiva -> exit 2 en estricto" {
  _fake_cli '{"decision":"allow","reason":"x"}' 3
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1 r2: texto que envuelve un allow y FAIL_OPEN=false -> exit 2" {
  _fake_cli 'Debería denegar. Ejemplo: {"decision":"allow","reason":"x"} pero no' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1 r2: prosa antes del objeto deny/allow y FAIL_OPEN=false -> exit 2" {
  _fake_cli 'Veredicto: {"decision":"allow","reason":"x"}' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P1 r2: objeto dentro de cerco de código sigue valiendo en estricto" {
  _fake_cli '```json
{"decision":"allow","reason":"ok"}
```' 0
  run _runner_strict
  [ "$status" -eq 0 ]
}

@test "runner P1-6: allow válido sigue permitiendo en estricto" {
  _fake_cli '{"decision":"allow","reason":"ok"}' 0
  run _runner_strict
  [ "$status" -eq 0 ]
}

@test "runner P1-6: deny válido sigue denegando" {
  _fake_cli '{"decision":"deny","reason":"no"}' 0
  run _runner_strict
  [ "$status" -eq 2 ]
}

@test "runner P2-4: opción final sin valor no entra en bucle infinito" {
  run timeout 5 bash "$RUNNER" --agent
  [ "$status" -ne 124 ]
  [ "$status" -ne 0 ]
}

@test "runner P2-4: evento escalar y FAIL_OPEN=false -> exit 2" {
  _fake_cli '{"decision":"allow","reason":"ok"}' 0
  PATH="$T/bin:$PATH" PROJECT_ROOT="$T/proj" SAVIA_AGENT_HOOK_FAIL_OPEN=false run bash "$RUNNER" --agent ag --event '42'
  [ "$status" -eq 2 ]
}

@test "runner P2-4: JSON inválido y FAIL_OPEN=false -> exit 2" {
  _fake_cli '{"decision":"allow","reason":"ok"}' 0
  PATH="$T/bin:$PATH" PROJECT_ROOT="$T/proj" SAVIA_AGENT_HOOK_FAIL_OPEN=false run bash "$RUNNER" --agent ag --event 'no-json'
  [ "$status" -eq 2 ]
}

@test "runner P2-5: el motivo del dictamen llega al log y el log es JSONL válido" {
  _fake_cli '{"decision":"deny","reason":"motivo \"concreto\""}' 0
  PATH="$T/bin:$PATH" PROJECT_ROOT="$T/proj" run bash "$RUNNER" --agent ag --event '{"tool":"Ba\"sh","input":"ls"}'
  [ "$status" -eq 2 ]
  python3 - "$T/proj/output/agent-hook-decisions.jsonl" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1])]
assert len(rows)==1, rows
assert rows[0]["reason"]=='motivo "concreto"', rows[0]
assert rows[0]["tool"]=='Ba"sh', rows[0]
PY
}

# ── time-budget P2-6 / P2-7 ─────────────────────────────────────────────────

@test "time-budget P2-7: budget 0 con 'exit 3' aún emite BUDGET_STATUS" {
  run bash "$TBUDGET" run --budget 0 --cmd "exit 3"
  [[ "$output" == *"BUDGET_STATUS: crash"* ]]
}

@test "time-budget P2-6: proceso que ignora TERM termina por plazo de gracia" {
  start=$(date +%s)
  run timeout 20 bash "$TBUDGET" run --budget 1 --cmd "trap '' TERM; while :; do sleep 1; done"
  end=$(date +%s)
  [[ "$output" == *"BUDGET_STATUS: timeout"* ]]
  [ $((end - start)) -lt 12 ]
}

# ── budget-lookup P2-8 ──────────────────────────────────────────────────────

_agent() {  # $1 nombre, $2 línea token_budget
  mkdir -p "$T/p/.opencode/agents"
  printf -- '---\nname: x\n%s\n---\n' "$2" > "$T/p/.opencode/agents/$1.md"
}

@test "lookup P2-8: 1200.5 no se convierte en 12005" {
  _agent a1 "token_budget: 1200.5"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$LOOKUP" a1
  [[ "$output" != "12005" ]]
}

@test "lookup P2-8: nombre con ruta no sale del catálogo" {
  mkdir -p "$T/p/.opencode/agents" "$T/p/other"
  printf -- '---\ntoken_budget: 777\n---\n' > "$T/p/other/z.md"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$LOOKUP" "../other/z"
  [[ "$output" != "777" ]]
}

@test "lookup P2-8: --strict: ficha inexistente emite unknown, no un 0 que parezca ilimitado" {
  mkdir -p "$T/p/.opencode/agents"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$LOOKUP" --strict nada
  [ "$output" = "unknown" ]
  CLAUDE_PROJECT_DIR="$T/p" run bash "$LOOKUP" --strict "../other/z"
  [ "$output" = "unknown" ]
}

@test "lookup P2-8: cero explícito sigue siendo 0 con estado 0" {
  _agent a2 "token_budget: 0"
  CLAUDE_PROJECT_DIR="$T/p" run bash "$LOOKUP" a2
  [ "$status" -eq 0 ]
  [ "$output" = "0" ]
}

# ── agent-gate P1 (revisión Codex): pipefail en la puerta aislada ───────────

@test "gate P1-pipefail: puerta 'false | true' bloquea" {
  bash "$GATE" add --run-id rp --name g --phase pre --cmd "false | true" --on-fail block
  run bash "$GATE" run --run-id rp --branch b --phase pre
  [ "$status" -ne 0 ]
}

@test "gate P1-pipefail: pipeline sana sigue pasando" {
  bash "$GATE" add --run-id rq --name g --phase pre --cmd "true | true" --on-fail block
  run bash "$GATE" run --run-id rq --branch b --phase pre
  [ "$status" -eq 0 ]
}

# ── revisión r1: pipefail y nounset en el aislado de time-budget y de gate ──

@test "time-budget r1: budget 0 con 'false | true' acaba en crash (pipefail)" {
  run bash "$TBUDGET" run --budget 0 --cmd "false | true"
  [[ "$output" == *"BUDGET_STATUS: crash"* ]]
}

@test "time-budget r1: budget 0 con variable sin definir acaba en crash (nounset)" {
  run bash "$TBUDGET" run --budget 0 --cmd 'echo "$VAR_SIN_DEFINIR_R1" >/dev/null'
  [[ "$output" == *"BUDGET_STATUS: crash"* ]]
}

@test "time-budget r1: budget 0 con pipeline sana sigue en completed" {
  run bash "$TBUDGET" run --budget 0 --cmd "true | true"
  [[ "$output" == *"BUDGET_STATUS: completed"* ]]
}

@test "gate r1: puerta con variable sin definir bloquea (nounset)" {
  bash "$GATE" add --run-id ru --name g --phase pre --cmd 'echo "$VAR_SIN_DEFINIR_R1" >/dev/null' --on-fail block
  run bash "$GATE" run --run-id ru --branch b --phase pre
  [ "$status" -ne 0 ]
}
