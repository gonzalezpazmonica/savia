#!/usr/bin/env bats
# Audit external 2026-12-11 (project-update): project-context, portfolio-graph, devops wrapper.

setup() { cd "$BATS_TEST_DIRNAME/.."; }

@test "project-context set rejects names with path separators" {
  ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/projects/ok" "$ws/outside"
  echo "# secret" > "$ws/outside/CLAUDE.md"
  SAVIA_WORKSPACE_DIR="$ws" run bash scripts/project-context.sh set "../outside"
  [ "$status" -ne 0 ]
  [ ! -f "$ws/.savia/active-project" ]
}

@test "project-context set rejects symlink escaping projects dir" {
  ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/projects" "$ws/outside"
  ln -s ../outside "$ws/projects/evil"
  SAVIA_WORKSPACE_DIR="$ws" run bash scripts/project-context.sh set evil
  [ "$status" -ne 0 ]
}

@test "project-context set still accepts a normal project" {
  ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/projects/ok"
  SAVIA_WORKSPACE_DIR="$ws" run bash scripts/project-context.sh set ok
  [ "$status" -eq 0 ]
}

@test "project-context status rejects a traversal name saved in active-project" {
  ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/projects/ok" "$ws/outside" "$ws/.savia"
  echo "# TOPSECRET-OUTSIDE" > "$ws/outside/CLAUDE.md"
  echo "../outside" > "$ws/.savia/active-project"
  SAVIA_WORKSPACE_DIR="$ws" run bash scripts/project-context.sh status
  [[ "$output" != *"TOPSECRET-OUTSIDE"* ]]
  [[ "$output" != *"Active project: ../outside"* ]]
}

@test "project-context detect rejects a traversal name in SAVIA_ACTIVE_PROJECT" {
  ws="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$ws/projects/ok" "$ws/outside"
  SAVIA_ACTIVE_PROJECT="../outside" SAVIA_WORKSPACE_DIR="$ws" run bash scripts/project-context.sh detect
  [[ "$output" != *"outside"* ]]
}

@test "portfolio-graph fails when the traversal cannot read a directory" {
  [ "$(id -u)" -ne 0 ] || skip "root ignora permisos"
  r="$BATS_TEST_TMPDIR/root"
  mkdir -p "$r/locked/sub"
  chmod 000 "$r/locked"
  run bash scripts/portfolio-graph.sh --root "$r"
  chmod 755 "$r/locked"
  [ "$status" -ne 0 ]
}

@test "project-update-devops wrapper fails early if the scanner is missing" {
  h="$BATS_TEST_TMPDIR/home"
  mkdir -p "$h/.azure/projects"
  echo '{"_codename":"x","org":"o","project":"p","iteration":"i"}' > "$h/.azure/projects/x.json"
  tmprepo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$tmprepo/scripts"
  cp scripts/project-update-devops.sh "$tmprepo/scripts/"
  cd "$tmprepo"
  HOME="$h" run bash scripts/project-update-devops.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: falta el scanner"* ]]
}
