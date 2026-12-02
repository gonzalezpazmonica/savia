#!/usr/bin/env bats
# Auditoría de mutación de #1651 (4c0291956): excepción de destino Labs/cúpulas en
# .claude/hooks/data-sovereignty-gate.sh. La excepción solo perdona
# confidential_high_confidence en un destino protegido no N1; cualquier otro BLOCK
# del clasificador (confianza inválida) sigue bloqueando, la ruta que decide es la
# normalizada y el registro de auditoría distingue la excepción de un permiso normal.
# Ref: docs/rules/domain/data-sovereignty.md,
#      docs/evidence/mutacion/pr1651-soberania-labs.md (supervivientes M03, M10, M11,
#      M12, M14, M18, M19).

setup() {
  local src="${BATS_TEST_DIRNAME}/.."
  HOOK="$src/.claude/hooks/data-sovereignty-gate.sh"
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/workspace"
  export SAVIA_WORKSPACE_DIR="$CLAUDE_PROJECT_DIR"
  export SAVIA_HOOK_PROFILE=security SAVIA_SHIELD_ENABLED=true
  export TEST_LABEL=confidential TEST_CONF=0.99
  AUDIT_LOG="$CLAUDE_PROJECT_DIR/output/data-sovereignty-audit.jsonl"
  CONTENT="Contenido sintético de investigación para comprobar la clasificación de confidencialidad sin datos personales ni credenciales."
  mkdir -p "$CLAUDE_PROJECT_DIR/"{scripts,config,output} "$BATS_TEST_TMPDIR/bin"
  # Solo se dobla classify; decide y su política son los reales del repo.
  cp "$src/scripts/sovereignty-decide.sh" "$CLAUDE_PROJECT_DIR/scripts/"
  cp "$src/config/sovereignty-thresholds.yaml" "$CLAUDE_PROJECT_DIR/config/"
  cat > "$CLAUDE_PROJECT_DIR/scripts/sovereignty-classify.sh" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
jq -nc --arg l "$TEST_LABEL" --arg c "$TEST_CONF" \
  '{label:$l,confidence:($c | tonumber? // $c),deterministic_matches:[]}'
STUB
  chmod +x "$CLAUDE_PROJECT_DIR/scripts/"*.sh
  # Fuerza el camino de respaldo sin depender del demonio ni de la red.
  printf '#!/usr/bin/env bash\nexit 7\n' > "$BATS_TEST_TMPDIR/bin/curl"
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

write_content() {
  jq -nc --arg path "$1" --arg content "$CONTENT" \
    '{tool_name:"Write",tool_input:{file_path:$path,content:$content}}' > "$BATS_TEST_TMPDIR/in.json"
  run bash "$HOOK" < "$BATS_TEST_TMPDIR/in.json"
}

@test "M03/M10/M19 invalid: confianza no numérica bloquea también en cúpula SaviaLabs" {
  export TEST_CONF=alta
  write_content /x/vaults/SaviaLabs/labs/research/a.md
  [ "$status" -eq 2 ]
  [[ "$output" == *"classifier_invalid_confidence"* ]]
  [[ "$output" != *"destino protegido, permitido"* ]]
  jq -se 'any(.[]; .verdict == "BLOCKED" and .reason == "classifier_invalid_confidence")
    and all(.[]; .verdict != "WARN")' "$AUDIT_LOG"
}

@test "M03/M10/M19 invalid: confianza no numérica bloquea también en labs de un worktree" {
  export TEST_CONF=alta
  write_content /x/labs-wt-foo/labs/research/a.md
  [ "$status" -eq 2 ]
  [[ "$output" == *"classifier_invalid_confidence"* ]]
}

@test "M14 traversal: vaults/../ que sale a un destino no protegido se decide por la ruta normalizada" {
  write_content /x/vaults/../savia/foo.md
  [ "$status" -eq 2 ]
  [[ "$output" == *"classifier_confidential_high_confidence"* ]]
  [[ "$output" != *"destino protegido, permitido"* ]]
}

@test "M14 traversal: labs/../../ que sale a la raíz no protegida sigue bloqueando" {
  write_content /x/savia/labs/../../foo.md
  [ "$status" -eq 2 ]
  [[ "$output" == *"classifier_confidential_high_confidence"* ]]
}

@test "M11/M12/M18: la excepción deja un registro WARN propio, distinto de un permiso normal" {
  write_content /x/vaults/SaviaLabs/labs/research/a.md
  [ "$status" -eq 0 ]
  [ "$(jq -s 'length' "$AUDIT_LOG")" -eq 1 ]
  jq -se '.[0] | .verdict == "WARN" and .reason == "classifier_confidential_protected"
    and .dest == "protected" and .layer == "fallback" and .label == "confidential"
    and .confidence == "0.99" and .file == "/x/vaults/SaviaLabs/labs/research/a.md"' "$AUDIT_LOG"
}
