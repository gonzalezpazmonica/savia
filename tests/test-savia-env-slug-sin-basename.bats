#!/usr/bin/env bats
# savia-env.sh lo cargan decenas de hooks en cada llamada: resolver el proyecto activo no puede lanzar un
# proceso por carpeta de projects/ (Hook Latency Gate en rojo tras #1849).

setup() {
  ENV_SH="$(cd "$BATS_TEST_DIRNAME/.." && pwd)/scripts/savia-env.sh"
  WS="$(mktemp -d "${BATS_TEST_TMPDIR}/ws.XXXXXX")"
  mkdir -p "$WS/projects" "$WS/bin"
  CALLS="$WS/basename.calls"
  printf '#!/bin/sh\necho x >> "%s"\nexec %s "$@"\n' "$CALLS" "$(command -v basename)" > "$WS/bin/basename"
  chmod +x "$WS/bin/basename"
}

slug() {
  cd "$WS" && env -u SAVIA_PROJECT_SLUG -u SAVIA_WORKSPACE_DIR CLAUDE_PROJECT_DIR="$WS" \
    PATH="$WS/bin:$PATH" GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" \
    bash -c 'source "$1"; printf "[%s]" "$SAVIA_PROJECT_SLUG"' _ "$ENV_SH"
}

@test "several projects: no active slug and no process per folder" {
  mkdir -p "$WS/projects/uno" "$WS/projects/dos" "$WS/projects/tres"
  run slug
  [[ "$status" -eq 0 ]]
  [[ "$output" == "[]" ]]
  [[ ! -e "$CALLS" ]]
}

@test "a single project keeps its name, spaces included, without basename" {
  mkdir -p "$WS/projects/gallinero del norte"
  run slug
  [[ "$output" == "[gallinero del norte]" ]]
  [[ ! -e "$CALLS" ]]
}

@test "edge: an empty projects folder gives an empty slug" {
  run slug
  [[ "$output" == "[]" ]]
}
