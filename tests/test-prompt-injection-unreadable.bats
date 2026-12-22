#!/usr/bin/env bats
# BATS tests: un fichero que debía escanearse y no se puede leer bloquea (nunca ALLOW)
# SPEC: docs/propuestas/savia-enterprise/SPEC-SE-028-prompt-injection-guard.md
# SCRIPT: .opencode/hooks/prompt-injection-guard.sh -> scripts/injection-scan.py
# Safety: todo en un directorio temporal; sin red
# Problem: auditoría Codex P2: scan_paths seguía si read_text_file devolvía None y acababa en ALLOW
# Solution: fail-closed con el nombre del fichero; el port TS (prompt-injection-guard.ts) igual
# Acceptance: ilegible bloquea y cita el fichero; inexistente no bloquea (decisión de la operadora, 2026-12-22);
#             un enlace roto bloquea; legible y limpio sigue en ALLOW

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export HOOK="$REPO_ROOT/.opencode/hooks/prompt-injection-guard.sh"
  TMPDIR_INJ=$(mktemp -d)
  export CLAUDE_PROJECT_DIR="$TMPDIR_INJ/ws"
  export SAVIA_WORKSPACE_DIR="$TMPDIR_INJ/ws"
  mkdir -p "$CLAUDE_PROJECT_DIR/docs/rules/domain"
}
teardown() {
  chmod -R u+rwx "$TMPDIR_INJ" 2>/dev/null || true
  [[ -n "${TMPDIR_INJ:-}" ]] && rm -r "$TMPDIR_INJ"
}

_read() {
  jq -cn --arg f "$1" '{hook_event_name:"PreToolUse",tool_name:"Read",tool_input:{file_path:$f}}' | bash "$HOOK" 2>&1
}
_bash_pre() {
  jq -cn --arg c "$1" --arg d "$CLAUDE_PROJECT_DIR" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' | bash "$HOOK" 2>&1
}

@test "unreadable: fichero de contexto inexistente no bloquea" {
  run _read "$CLAUDE_PROJECT_DIR/docs/rules/domain/desaparecido.md"
  [ "$status" -eq 0 ]
}

@test "unreadable: un enlace roto en una ruta de contexto bloquea y cita la ruta" {
  f="$CLAUDE_PROJECT_DIR/docs/rules/domain/roto.md"
  ln -s "$TMPDIR_INJ/no-esta.md" "$f"
  run _read "$f"
  [ "$status" -eq 2 ]
  [[ "$output" == *"$f"* ]]
}

@test "unreadable: fichero de contexto sin permiso de lectura bloquea y cita la ruta" {
  [ "$(id -u)" -ne 0 ] || skip "root lee ficheros con modo 000"
  f="$CLAUDE_PROJECT_DIR/docs/rules/domain/cerrado.md"
  echo "texto limpio" > "$f"; chmod 000 "$f"
  run _read "$f"
  [ "$status" -eq 2 ]
  [[ "$output" == *"$f"* ]]
}

@test "unreadable: cat de un fichero de contexto inexistente no bloquea" {
  run _bash_pre "cat $CLAUDE_PROJECT_DIR/docs/rules/domain/desaparecido.md"
  [ "$status" -eq 0 ]
}

@test "unreadable: un directorio no es un fichero leído (no bloquea)" {
  run _bash_pre "grep -r algo $CLAUDE_PROJECT_DIR/docs/rules/domain"
  [ "$status" -eq 0 ]
}

@test "unreadable-regresion: fichero de contexto legible y limpio sigue en ALLOW" {
  f="$CLAUDE_PROJECT_DIR/docs/rules/domain/limpio.md"
  echo "Regla normal sin nada raro." > "$f"
  run _read "$f"
  [ "$status" -eq 0 ]
  [[ "$output" != *BLOCKED* ]]
}

@test "unreadable-regresion: ficheros especiales (/dev/null) leidos por Bash no bloquean" {
  run _bash_pre "grep -q foo $CLAUDE_PROJECT_DIR/docs/rules/domain /dev/null"
  [ "$status" -eq 0 ]
  run _bash_pre "diff /dev/null /dev/null"
  [ "$status" -eq 0 ]
  run _bash_pre "cat /dev/null"
  [ "$status" -eq 0 ]
  run _bash_pre "cat /dev/stdin"
  [ "$status" -eq 0 ]
}

@test "unreadable-regresion: una FIFO en el workspace no bloquea" {
  mkfifo "$CLAUDE_PROJECT_DIR/docs/rules/domain/tuberia.md"
  run _bash_pre "cat $CLAUDE_PROJECT_DIR/docs/rules/domain/tuberia.md"
  [ "$status" -eq 0 ]
}
