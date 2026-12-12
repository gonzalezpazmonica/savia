#!/usr/bin/env bats
# Tests for Era 110 — Autonomous Pipeline Engine
# Ref: .claude/templates/pipeline/ci-template.yaml

setup() {
  cd "$BATS_TEST_DIRNAME/../.." || exit 1
  ROOT="$PWD"
  TMPDIR_PE=$(mktemp -d)
}

teardown() {
  rm -rf "$TMPDIR_PE"
}

@test "pipeline-engine.sh exists and is executable" {
  [ -x "$ROOT/scripts/pipeline-engine.sh" ]
}

@test "pipeline-stage-runner.sh exists and is executable" {
  [ -x "$ROOT/scripts/pipeline-stage-runner.sh" ]
}

@test "CI template exists" {
  [ -f "$ROOT/.claude/templates/pipeline/ci-template.yaml" ]
}

@test "pipeline-local-run command exists" {
  [ -f "$ROOT/.opencode/commands/pipeline-local-run.md" ]
}

@test "pipeline engine dry-run parses template" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-engine.sh $ROOT/.claude/templates/pipeline/ci-template.yaml --dry-run"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "dry-run"
  echo "$output" | grep -q "build"
}

@test "stage runner outputs valid JSON result" {
  local tmp; tmp=$(mktemp -d)
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name test-stage --command 'echo ok' --output-dir $tmp"
  [ "$status" -eq 0 ]
  [ -f "$tmp/stage-test-stage.json" ]
  python3 -c "import json; json.load(open('$tmp/stage-test-stage.json'))"
  rm -rf "$tmp"
}

@test "stage runner handles failing command" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name fail-stage --command 'exit 1' --output-dir $TMPDIR_PE"
  [ "$status" -ne 0 ]
  grep -q '"status": "failed"' "$TMPDIR_PE/stage-fail-stage.json"
}

# ── Negative cases ──

@test "pipeline engine fails on missing template" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-engine.sh /nonexistent/template.yaml --dry-run"
  [ "$status" -ne 0 ]
}

@test "pipeline engine handles invalid YAML without crash" {
  echo "{{invalid yaml" > "$TMPDIR_PE/bad.yaml"
  run bash -c "echo '' | $ROOT/scripts/pipeline-engine.sh $TMPDIR_PE/bad.yaml --dry-run 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"no stages"* ]]
}

@test "stage runner fails without required args" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh 2>&1"
  [ "$status" -ne 0 ]
}

# ── Edge cases ──

@test "stage runner JSON result has status field" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name edge-stage --command 'echo ok' --output-dir $TMPDIR_PE"
  [ "$status" -eq 0 ]
  python3 -c "import json; d=json.load(open('$TMPDIR_PE/stage-edge-stage.json')); assert 'status' in d"
}

@test "CI template has build stage defined" {
  grep -q "build" "$ROOT/.claude/templates/pipeline/ci-template.yaml"
}

@test "pipeline-engine.sh has safety headers" {
  grep -q "set -[euo]" "$ROOT/scripts/pipeline-engine.sh" || grep -q "set -[euo]*o pipefail" "$ROOT/scripts/pipeline-engine.sh"
}

@test "dry-run output contains expected structure" {
  # Ref: docs/rules/domain/parallel-execution.md
  run bash -c "echo '' | $ROOT/scripts/pipeline-engine.sh $ROOT/.claude/templates/pipeline/ci-template.yaml --dry-run"
  [ "$status" -eq 0 ]
  [[ "$output" == *"dry-run"* ]]
  [[ "$output" == *"build"* ]]
}

@test "stage runner handles empty command gracefully" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name empty-cmd --command '' --output-dir $TMPDIR_PE 2>&1"
  [ "$status" -eq 0 ] || [ "$status" -eq 1 ]
}

@test "pipeline engine with no stages leaves no orphan output dir" {
  echo "{{invalid yaml" > "$TMPDIR_PE/bad2.yaml"
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/bad2.yaml' 2>&1"
  [ "$status" -eq 1 ]
  [ ! -e "$TMPDIR_PE/cwd/output/pipeline-runs" ]
}

# ── Auditoría externa 2026-12-11 (aud2 pipeline-engine) ──

@test "dry-run real no ejecuta el comando de la definicion" {
  cat > "$TMPDIR_PE/p.yaml" <<EOF
name: "t"
stages:
  - name: touch
    command: "touch $TMPDIR_PE/EXECUTED"
EOF
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/p.yaml' --dry-run"
  [ "$status" -eq 0 ]
  [ ! -e "$TMPDIR_PE/EXECUTED" ]
  [[ "$output" == *"dry-run"* ]]
}

@test "motor rechaza opciones desconocidas sin ejecutar nada" {
  printf 'name: "t"\nstages:\n  - name: touch\n    command: "touch %s/EXECUTED"\n' "$TMPDIR_PE" > "$TMPDIR_PE/q.yaml"
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/q.yaml' --bogus 2>&1"
  [ "$status" -ne 0 ]
  [ ! -e "$TMPDIR_PE/EXECUTED" ]
}

@test "etapa agent no se marca como exitosa sin ejecutarse" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name chk --agent security-guardian --output-dir $TMPDIR_PE"
  [ "$status" -ne 0 ]
  ! grep -q '"status": "success"' "$TMPDIR_PE/stage-chk.json"
}

@test "motor cuenta como fallo una etapa agent" {
  cat > "$TMPDIR_PE/a.yaml" <<EOF
name: "t"
stages:
  - name: chk
    agent: security-guardian
EOF
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/a.yaml'"
  [ "$status" -ne 0 ]
}

@test "fallo dentro de una tuberia no se oculta (pipefail)" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name pipe --command 'false | true' --output-dir $TMPDIR_PE"
  [ "$status" -ne 0 ]
  grep -q '"status": "failed"' "$TMPDIR_PE/stage-pipe.json"
}

@test "nombre de etapa con separadores o .. se rechaza y no escapa" {
  mkdir -p "$TMPDIR_PE/out/stage-x"
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name 'x/../../escaped' --command 'echo ok' --output-dir $TMPDIR_PE/out"
  [ "$status" -ne 0 ]
  [ ! -e "$TMPDIR_PE/escaped.log" ]
  [ ! -e "$TMPDIR_PE/escaped.json" ]
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name '..' --command 'echo ok' --output-dir $TMPDIR_PE/out"
  [ "$status" -ne 0 ]
}

@test "el entorno heredado no llega al comando ni al log" {
  AUDIT_DUMMY_VAL=valor-ficticio-12345 run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name envs --command env --output-dir $TMPDIR_PE"
  [ "$status" -eq 0 ]
  ! grep -q "valor-ficticio-12345" "$TMPDIR_PE/stage-envs.log"
}

@test "variable permitida expresamente si llega al comando" {
  AUDIT_OK_VAR=visible-ok PIPELINE_ENV_ALLOW="AUDIT_OK_VAR" run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name envok --command env --output-dir $TMPDIR_PE"
  [ "$status" -eq 0 ]
  grep -q "visible-ok" "$TMPDIR_PE/stage-envok.log"
}

@test "nombre con comillas rechazado: nunca produce JSON invalido" {
  run bash -c "echo '' | $ROOT/scripts/pipeline-stage-runner.sh --name 'bad\"name' --command 'echo ok' --output-dir $TMPDIR_PE"
  [ "$status" -ne 0 ]
}

# ── Revisión ronda 1 ──

@test "etapa dependiente de una etapa agent no ejecutada se salta" {
  cat > "$TMPDIR_PE/d.yaml" <<EOF
name: "t"
stages:
  - name: gate
    agent: security-guardian
  - name: deploy
    command: "touch $TMPDIR_PE/DEPLOYED"
    depends_on: [gate]
EOF
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/d.yaml'"
  [ "$status" -ne 0 ]
  [ ! -e "$TMPDIR_PE/DEPLOYED" ]
  [[ "$output" == *"skipped"* ]]
}

@test "nombre de etapa entre comillas en el YAML se acepta" {
  cat > "$TMPDIR_PE/qn.yaml" <<EOF
name: "t"
stages:
  - name: "quoted"
    command: "echo hi"
EOF
  mkdir -p "$TMPDIR_PE/cwd"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/qn.yaml'"
  [ "$status" -eq 0 ]
  [[ "$output" != *"invalid stage name"* ]]
}

@test "el nombre del pipeline se muestra sin error de sed" {
  mkdir -p "$TMPDIR_PE/cwd"
  printf 'name: "Mi Pipeline"\nstages:\n  - name: a\n    command: "true"\n' > "$TMPDIR_PE/n.yaml"
  run bash -c "cd '$TMPDIR_PE/cwd' && echo '' | $ROOT/scripts/pipeline-engine.sh '$TMPDIR_PE/n.yaml' --dry-run 2>&1"
  [[ "$output" == *"Pipeline: Mi Pipeline"* ]]
  [[ "$output" != *"sed:"* ]]
}

@test "el runner limpia el fichero temporal del comando ante una señal" {
  grep -q "trap .*CMD_FILE.* EXIT" "$ROOT/scripts/pipeline-stage-runner.sh"
}

@test "la doc de pipeline-local-run menciona PIPELINE_ENV_ALLOW" {
  grep -q "PIPELINE_ENV_ALLOW" "$ROOT/.claude/commands/pipeline-local-run.md"
}

@test "la lista base del lint no arrastra la entrada muerta del runner" {
  ! grep -qF 'bash -c "$COMMAND"' "$ROOT/scripts/lint-dato-en-programa.baseline"
}

@test "safety headers: set -uo pipefail y bash -o pipefail interno" {
  grep -qE '^set -[a-z]*o pipefail' "$ROOT/scripts/pipeline-engine.sh"
  grep -q 'bash -o pipefail ' "$ROOT/scripts/pipeline-stage-runner.sh"
}
