#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home" CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/ws" PROJECT_ROOT="$BATS_TEST_TMPDIR/store"
  export CLAUDE_CONFIG_DIR="$HOME/.claude" SAVIA_MEMORY_INDEX_FILE="$BATS_TEST_TMPDIR/index"
  mkdir -p "$CLAUDE_PROJECT_DIR" "$PROJECT_ROOT/output" "$HOME/.claude/projects/p"
  slug=$(echo "$CLAUDE_PROJECT_DIR" | sed 's|[/:\\]|-|g; s|^-||')
  hot="$HOME/.claude/projects/$slug/memory/session-hot.md"
  mkdir -p "$(dirname "$hot")"
  transcript="$HOME/.claude/projects/p/transcript"
  printf '%s\n' '{"type":"user","message":{"content":"Vamos con PostgreSQL para los datos"}}' > "$transcript"
  payload=$(printf '{"transcript_path":"%s"}' "$transcript")
  printf 'sentinel\n' > "$HOME/target"
}
@test "no escribe a través de session-hot simbólico" {
  ln -s "$HOME/target" "$hot"
  run bash "$ROOT/.claude/hooks/pre-compact-backup.sh" <<< "$payload"
  [ "$(cat "$HOME/target")" = sentinel ]
}
@test "no trunca el destino de session-hot.tmp simbólico" {
  for n in {1..81}; do echo line; done > "$hot"
  ln -s "$HOME/target" "$hot.tmp"
  run bash "$ROOT/.claude/hooks/pre-compact-backup.sh" <<< "$payload"
  [ "$(cat "$HOME/target")" = sentinel ]
}
