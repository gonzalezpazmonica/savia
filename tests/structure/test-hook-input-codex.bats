#!/usr/bin/env bats

# TDD cruzado Codex: contrato por propiedades del extractor y efecto en un guard.
# No presupone la implementación deseada: los tests rojos señalan Bash que termina permitido.

setup() {
  LIB="$BATS_TEST_DIRNAME/../../.claude/hooks/lib/hook-input.sh"
  GUARD="$BATS_TEST_DIRNAME/../../.claude/hooks/block-infra-destructive.sh"
}

extract_with_jq() {
  source "$LIB"
  hook_extract_command "$1" || return $?
  printf 'HOOK_COMMAND=%s\n' "$HOOK_COMMAND"
}

# Ejecuta en la misma shell, ocultando jq para cubrir el fallback sin alterar el host.
extract_without_jq() {
  source "$LIB"
  command() {
    if [[ "${1:-}" == -v && "${2:-}" == jq ]]; then return 1; fi
    builtin command "$@"
  }
  hook_extract_command "$1" || return $?
  printf 'HOOK_COMMAND=%s\n' "$HOOK_COMMAND"
}

@test "jq: Bash válido extrae command; herramienta distinta no inventa comando" {
  if ! command -v jq >/dev/null; then skip "jq no disponible para variante jq"; fi
  run extract_with_jq '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'HOOK_COMMAND=terraform destroy'* ]]

  run extract_with_jq '{"tool_name":"Read","tool_input":{"file_path":"x"}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'HOOK_COMMAND='* ]]
}

@test "jq: Bash sin command, null o tipo no string debe quedar sin evaluar y bloqueado" {
  if ! command -v jq >/dev/null; then skip "jq no disponible para variante jq"; fi
  for input in \
    '{"tool_name":"Bash","tool_input":{}}' \
    '{"tool_name":"Bash","tool_input":{"command":null}}' \
    '{"tool_name":"Bash","tool_input":{"command":17}}'; do
    run extract_with_jq "$input"
    printf 'observado jq: status=%s output=<%s> input=%s\n' "$status" "$output" "$input"
    [ "$status" -eq 2 ]
  done
}

@test "jq: JSON malformado bloquea; otra herramienta no activa comando" {
  if ! command -v jq >/dev/null; then skip "jq no disponible para variante jq"; fi
  run extract_with_jq '{"tool_name":"Bash","tool_input":{"command":'
  printf 'observado jq malformado: status=%s output=<%s>\n' "$status" "$output"
  [ "$status" -eq 2 ]

  run extract_with_jq '{"tool_name":"Search","tool_input":{"query":"terraform destroy"}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'HOOK_COMMAND='* ]]
}

@test "sin jq: Bash válido se extrae y otra herramienta se ignora" {
  run extract_without_jq '{"tool_name":"Bash","tool_input":{"command":"terraform destroy"}}'
  [ "$status" -eq 0 ]
  [[ "$output" == *'HOOK_COMMAND=terraform destroy'* ]]
  run extract_without_jq '{"tool_name":"Read","tool_input":{"file_path":"x"}}'
  [ "$status" -eq 0 ]
  [ -z "$HOOK_COMMAND" ]
}

@test "sin jq: Bash sin command, null o no-string debe bloquearse" {
  for input in \
    '{"tool_name":"Bash","tool_input":{}}' \
    '{"tool_name":"Bash","tool_input":{"command":null}}' \
    '{"tool_name":"Bash","tool_input":{"command":17}}'; do
    run extract_without_jq "$input"
    printf 'observado sin jq: status=%s output=<%s> input=%s\n' "$status" "$output" "$input"
    [ "$status" -eq 2 ]
  done
}

@test "sin jq: JSON malformado de Bash bloquea; el guard infra no permite terraform destroy no evaluable" {
  run extract_without_jq '{"tool_name":"Bash","tool_input":{"command":'
  printf 'observado sin jq malformado: status=%s output=<%s>\n' "$status" "$output"
  [ "$status" -eq 2 ]

  run bash "$GUARD" <<<'{"tool_name":"Bash","tool_input":{}}'
  printf 'observado guard infra sin command: status=%s\n' "$status"
  [ "$status" -eq 2 ]
}
