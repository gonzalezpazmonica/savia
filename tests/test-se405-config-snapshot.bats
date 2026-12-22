#!/usr/bin/env bats
# Ref: docs/specs/SE-405-harness-observability-increments.spec.md (Slice 2, AC4-AC6)
# HOME y directorio de snapshots temporales: nunca toca ~/.savia real.

setup() {
  export TMPDIR="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  SCRIPT="$BATS_TEST_DIRNAME/../scripts/config-snapshot.sh"
  HOOK="$BATS_TEST_DIRNAME/../.claude/hooks/config-snapshot-hook.sh"
  export SAVIA_CONFIG_SNAPSHOT_DIR="$TMPDIR/snaps"
  WS="$TMPDIR/ws"; mkdir -p "$WS/.claude"
  CFG="$WS/.claude/settings.json"
  echo '{"v":1}' > "$CFG"
  # Proyecto actual = $WS (restore solo escribe dentro de él o en los vigilados de HOME).
  unset CLAUDE_PROJECT_DIR; export GIT_CEILING_DIRECTORIES="$TMPDIR"; cd "$WS"
}

teardown() { cd /; }

hook_payload() { printf '{"tool_name":"%s","tool_input":{"file_path":"%s"},"cwd":"%s"}' "$1" "$2" "$WS"; }

@test "safety: script declares set -uo pipefail" {
  head -3 "$SCRIPT" | grep -q 'set -uo pipefail'
}

@test "AC4: snapshot stores content identical to the file before the edit" {
  run bash "$SCRIPT" snapshot "$CFG"
  [ "$status" -eq 0 ]
  snap=$(ls "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/" | head -1)
  cmp "$CFG" "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/$snap"
}

@test "AC4: the PreToolUse hook snapshots a watched file and never blocks" {
  run bash -c "$(declare -f hook_payload); WS='$WS'; hook_payload Edit '$CFG' | bash '$HOOK'"
  [ "$status" -eq 0 ]
  [ "$(ls "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/" | grep -vc "\.path$")" -eq 1 ]
}

@test "negative: the hook ignores files that are not watched" {
  echo x > "$WS/other.json"
  run bash -c "$(declare -f hook_payload); WS='$WS'; hook_payload Write '$WS/other.json' | bash '$HOOK'"
  [ "$status" -eq 0 ]
  [ ! -d "$SAVIA_CONFIG_SNAPSHOT_DIR" ] || [ -z "$(ls "$SAVIA_CONFIG_SNAPSHOT_DIR")" ]
}

@test "AC5: restore without --confirm exits 2 and changes nothing" {
  bash "$SCRIPT" snapshot "$CFG" >/dev/null
  id=$(bash "$SCRIPT" list "$CFG" | awk 'NR==1{print $1}')
  echo '{"v":2}' > "$CFG"
  run bash "$SCRIPT" restore "$id"
  [ "$status" -eq 2 ]
  grep -q '"v":2' "$CFG"
}

@test "AC5: restore --confirm restores and snapshots the replaced state first" {
  bash "$SCRIPT" snapshot "$CFG" >/dev/null
  id=$(bash "$SCRIPT" list "$CFG" | awk 'NR==1{print $1}')
  echo '{"v":2}' > "$CFG"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 0 ]
  grep -q '"v":1' "$CFG"
  grep -rq '"v":2' "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/"
}

@test "AC6: retention keeps at most 30 snapshots per file" {
  for i in $(seq 1 33); do echo "{\"v\":$i}" > "$CFG"; bash "$SCRIPT" snapshot "$CFG" >/dev/null; done
  [ "$(ls "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/" | grep -vc "\.path$")" -eq 30 ]
  grep -rq '"v":33' "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/"
  ! grep -rq '"v":1}' "$SAVIA_CONFIG_SNAPSHOT_DIR/settings.json/"
}

@test "missing: snapshot of a nonexistent file exits 1" {
  run bash "$SCRIPT" snapshot "$WS/nope.json"
  [ "$status" -eq 1 ]
}

@test "invalid: restore of an unknown id exits 1" {
  run bash "$SCRIPT" restore "settings.json/does-not-exist" --confirm
  [ "$status" -eq 1 ]
}

@test "empty: no arguments prints usage and exits 2" {
  run bash "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage"* ]]
}

# --- Revisión independiente (Codex) P1: confinamiento del destino de restore ---

mk_snap() { bash "$SCRIPT" snapshot "$CFG" >/dev/null; id=$(bash "$SCRIPT" list "$CFG" | awk 'NR==1{print $1}'); }

@test "P1: restore rejects a tampered .path pointing outside watched configs" {
  mk_snap
  victim="$TMPDIR/evil/settings.json"; mkdir -p "$TMPDIR/evil"; echo orig > "$victim"
  printf '%s\n' "$victim" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  [ "$(cat "$victim")" = orig ]
}

@test "P1: restore rejects a dot-dot .path" {
  mk_snap
  printf '%s\n' "$WS/.claude/../.claude/settings.json" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  echo '{"v":2}' > "$CFG"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  grep -q '"v":2' "$CFG"
}

@test "P1: restore rejects a target reached through a symlinked directory" {
  mk_snap
  mkdir -p "$TMPDIR/real/.claude"; echo '{"v":9}' > "$TMPDIR/real/.claude/settings.json"
  ln -s "$TMPDIR/real" "$TMPDIR/link"
  printf '%s\n' "$TMPDIR/link/.claude/settings.json" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  grep -q '"v":9' "$TMPDIR/real/.claude/settings.json"
}

# Codex #1828 P1: el destino se limita al proyecto actual y a los vigilados de HOME.
@test "P1: restore rejects a canonical .path pointing to another directory's config" {
  mk_snap
  victim="$TMPDIR/ajeno/.claude/settings.json"; mkdir -p "${victim%/*}"; echo orig > "$victim"
  printf '%s\n' "$victim" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  [[ "$output" == *"fuera del proyecto actual"* ]]
  [ "$(cat "$victim")" = orig ]
}

@test "P1: a sibling directory sharing the project's name prefix is outside it" {
  mk_snap
  victim="$WS-otro/.claude/settings.json"; mkdir -p "${victim%/*}"; echo orig > "$victim"
  printf '%s\n' "$victim" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  [ "$(cat "$victim")" = orig ]
}

@test "P1: without CLAUDE_PROJECT_DIR the current project is the git toplevel" {
  git init -q "$WS"; mk_snap; echo '{"v":2}' > "$CFG"
  unset CLAUDE_PROJECT_DIR
  mkdir "$WS/sub"; cd "$WS/sub"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 0 ]
  grep -q '"v":1' "$CFG"
}

@test "P1: HOME as current directory does not open every project under it" {
  export HOME="$TMPDIR/home"; victim="$HOME/otro/.claude/settings.json"
  mkdir -p "${victim%/*}"; echo orig > "$victim"
  mk_snap; printf '%s\n' "$victim" > "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  unset CLAUDE_PROJECT_DIR; export GIT_CEILING_DIRECTORIES="$TMPDIR"
  cd "$HOME"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  [ "$(cat "$victim")" = orig ]
}

@test "P1: watched files of HOME restore from any project" {
  export HOME="$TMPDIR/home"
  for f in .claude/settings.json .claude/settings.local.json .config/opencode/opencode.json .savia/preferences.yaml; do
    mkdir -p "$HOME/$(dirname "$f")"; echo before > "$HOME/$f"
    id=$(bash "$SCRIPT" snapshot "$HOME/$f"); echo after > "$HOME/$f"
    run bash "$SCRIPT" restore "$id" --confirm
    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/$f")" = before ]
  done
}

@test "P1: restore rejects a symlinked .path file" {
  mk_snap
  echo "$CFG" > "$TMPDIR/otherpath"
  rm "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"; ln -s "$TMPDIR/otherpath" "$SAVIA_CONFIG_SNAPSHOT_DIR/$id.path"
  echo '{"v":2}' > "$CFG"
  run bash "$SCRIPT" restore "$id" --confirm
  [ "$status" -eq 1 ]
  grep -q '"v":2' "$CFG"
}
