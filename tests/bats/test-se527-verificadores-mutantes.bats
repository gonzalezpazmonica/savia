#!/usr/bin/env bats
# Ref: SE-527 S1 H1/H2 (PR #1622); auditoría de mutación en
# docs/evidence/mutacion/pr1622-se527-verificadores.md.
# Cada test mata un mutante que sobrevivía a test-se527-huecos-verificadores.bats
# (Bxx = judge-routing-verify.sh, Pxx = se527_retired_refs.py) o fija un defecto
# real (Dx): filas YAML válidas que el verificador no leía y daba por buenas.
# Los nombres son inventados: nunca uno de los cuatro agentes retirados.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  VERIFY="$REPO_ROOT/scripts/judge-routing-verify.sh"
  CHECKER="$REPO_ROOT/tests/se527_retired_refs.py"
  TMP="$(mktemp -d)"
  ROOT="$TMP/root"
  ROUTING="$ROOT/config/judge-routing.yaml"
  AGENTS="$ROOT/.opencode/agents"
  CMD="$ROOT/.claude/commands/ejemplo.md"
  mkdir -p "$AGENTS" "$ROOT/config" "$ROOT/.claude/commands"
  printf '# Agente ficticio\n' > "$AGENTS/fixture-judge.md"
  GHOST=fantasma-judge
}

teardown() {
  rm -rf "$TMP"
}

verify() {
  run env PROJECT_ROOT="$ROOT" JUDGE_ROUTING_FILE="$ROUTING" \
    JUDGE_AGENTS_DIR="$AGENTS" bash "$VERIFY"
  echo "$output"
}

check() {
  run python3 "$CHECKER" --root "$ROOT" "$GHOST"
  echo "$output"
}

assert_pass() {
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS"* ]]
  [[ "$output" != *"STALE ROW"* ]]
}

assert_fail() {
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}

# ── judge-routing-verify.sh ────────────────────────────────────────────

@test "B04 fail-open: una clave que solo termina en agent no cuenta como fila del juez" {
  printf '# Agente ficticio\n' > "$AGENTS/escalado-judge.md"
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n    fallback_agent: escalado-judge\n' > "$ROUTING"
  verify
  assert_fail
  [[ "$output" == *"MISSING ROW: escalado-judge"* ]]
}

@test "B03 ancla: el texto agent: dentro de un rationale no es una fila" {
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n    rationale: "Escala al agent: humano"\n' > "$ROUTING"
  verify
  assert_pass
}

@test "B05 comentario: agent: nombre # comentario lee solo el nombre" {
  printf 'judges:\n  - agent: fixture-judge  # juez de prueba\n    mode: disabled\n' > "$ROUTING"
  verify
  assert_pass
}

@test "B06 borde: espacios y retorno de carro finales no forman parte del nombre" {
  printf 'judges:\n  - agent: fixture-judge   \r\n    mode: disabled\r\n' > "$ROUTING"
  verify
  assert_pass
}

@test "B10 fail-closed: un nombre con ../ no sale del directorio de agentes" {
  printf '# Agente fuera\n' > "$ROOT/.opencode/fuera-judge.md"
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - agent: ../fuera-judge\n    mode: disabled\n' > "$ROUTING"
  verify
  assert_fail
  [[ "$output" == *"STALE ROW: ../fuera-judge"* ]]
}

@test "B11 borde: un directorio llamado nombre.md no es un fichero de agente" {
  mkdir -p "$AGENTS/hueco-judge.md"
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - agent: hueco-judge\n    mode: disabled\n' > "$ROUTING"
  verify
  assert_fail
  [[ "$output" == *"STALE ROW: hueco-judge"* ]]
}

@test "B14 fail-closed: directorio de agentes inexistente con routing vacío no pasa" {
  printf 'judges: []\n' > "$ROUTING"
  run env PROJECT_ROOT="$ROOT" JUDGE_ROUTING_FILE="$ROUTING" \
    JUDGE_AGENTS_DIR="$TMP/no-existe" bash "$VERIFY"
  [ "$status" -eq 2 ]
  [[ "$output" != *"PASS"* ]]
}

@test "B15 fail-closed: routing inexistente sin jueces en disco no pasa" {
  mv "$AGENTS/fixture-judge.md" "$AGENTS/fixture-worker.md"
  run env PROJECT_ROOT="$ROOT" JUDGE_ROUTING_FILE="$TMP/no-existe.yaml" \
    JUDGE_AGENTS_DIR="$AGENTS" bash "$VERIFY"
  [ "$status" -eq 2 ]
  [[ "$output" != *"PASS"* ]]
}

@test "D1 fail-closed: valor de agent en la línea siguiente no esconde una fila colgante" {
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - agent:\n      %s\n    mode: disabled\n' "$GHOST" > "$ROUTING"
  verify
  assert_fail
}

@test "D2 fail-closed: fila en flujo YAML no esconde una fila colgante" {
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - {mode: disabled, agent: %s}\n' "$GHOST" > "$ROUTING"
  verify
  assert_fail
}

@test "D3 fail-closed: clave agent entre comillas no esconde una fila colgante" {
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - "agent": %s\n    mode: disabled\n' "$GHOST" > "$ROUTING"
  verify
  assert_fail
}

@test "D4 fail-closed: agent con cadena vacía no es una fila válida" {
  printf 'judges:\n  - agent: fixture-judge\n    mode: disabled\n  - agent: ""\n    mode: disabled\n' > "$ROUTING"
  verify
  assert_fail
}

@test "D negativo: comentarios con agent: y filas canónicas siguen pasando" {
  printf '# Cada agent: debe tener fila\njudges:\n  - agent: fixture-judge\n    mode: disabled\n    rationale: "Escala al agent: humano"\n' > "$ROUTING"
  verify
  assert_pass
}

# ── se527_retired_refs.py ──────────────────────────────────────────────

@test "P07 multilínea: agent: con el nombre en la línea siguiente es un hallazgo" {
  printf '# Fixture\n\nagent:\n  %s\n' "$GHOST" > "$CMD"
  check
  [ "$status" -eq 1 ]
  [[ "$output" =~ \.claude/commands/ejemplo\.md:(3|4): ]]
}

@test "P09 multilínea: Task( con el nombre en la línea siguiente es un hallazgo" {
  printf '# Fixture\n\nTask(\n  %s, prompt)\n' "$GHOST" > "$CMD"
  check
  [ "$status" -eq 1 ]
  [[ "$output" =~ \.claude/commands/ejemplo\.md:(3|4): ]]
}

@test "P03 comillas: subagent_type con comilla abierta y el nombre seguido de más texto es un hallazgo" {
  printf '# Fixture\n\nsubagent_type: "%s, otro-judge"\n' "$GHOST" > "$CMD"
  check
  [ "$status" -eq 1 ]
  [[ "$output" == *"ejemplo.md:3:"* ]]
}

@test "P08 negativo: una clave que termina en -agent no es la clave agent" {
  printf '# Fixture\n\nrevisor-agent: %s\n' "$GHOST" > "$CMD"
  check
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS: 0 referencia"* ]]
}

@test "P10 línea: fila de tabla, lista YAML, comillas y ruta de agente son hallazgos" {
  printf '# Fixture\n\n| %s | juez |\n- %s\nusa "%s"\nver agents/%s.md\n' \
    "$GHOST" "$GHOST" "$GHOST" "$GHOST" > "$CMD"
  check
  [ "$status" -eq 1 ]
  [[ "$output" == *"ejemplo.md:3:"* ]]
  [[ "$output" == *"ejemplo.md:4:"* ]]
  [[ "$output" == *"ejemplo.md:5:"* ]]
  [[ "$output" == *"ejemplo.md:6:"* ]]
}
