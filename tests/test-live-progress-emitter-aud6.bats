#!/usr/bin/env bats
# Auditoría aud6 hooks-registro: live-progress-emitter.sh
# P2-1 duración ausente no debe mostrarse como 0ms; P2-2 truncado UTF-8 por caracteres.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/.claude/hooks/live-progress-emitter.sh"
  TMPH=$(mktemp -d)
  mkdir -p "$TMPH/.savia"
}
teardown() { rm -rf "$TMPH"; }

emit() { printf '%s' "$1" | HOME="$TMPH" SAVIA_LIVE_PROGRESS=on bash "$SCRIPT" 2>&1 >/dev/null; }

@test "duracion medida se muestra" {
  run emit '{"tool_name":"Read","tool_input":{"file_path":"/a/b.txt"},"duration_ms":333}'
  [[ "$output" == *"[333ms]" ]]
}

@test "duracion ausente no se muestra como 0ms" {
  run emit '{"tool_name":"Read","tool_input":{"file_path":"/a/b.txt"}}'
  [[ "$output" != *"[0ms]"* ]]
  [[ "$output" == *"[?ms]" ]]
}

@test "duracion 0 medida si se muestra como 0ms" {
  run emit '{"tool_name":"Read","tool_input":{"file_path":"/a/b.txt"},"duration_ms":0}'
  [[ "$output" == *"[0ms]" ]]
}

@test "truncado Bash no corta un caracter UTF-8" {
  desc="$(printf 'a%.0s' $(seq 59))á"
  json=$(jq -nc --arg d "$desc" '{tool_name:"Bash",tool_input:{description:$d}}')
  out=$(emit "$json")
  printf '%s' "$out" | iconv -f UTF-8 -t UTF-8 >/dev/null
  [[ "$out" == *"${desc}"* ]]
}

@test "truncado Agent y Glob UTF-8 validos" {
  desc="$(printf 'ñ%.0s' $(seq 80))"
  for t in Agent Glob; do
    json=$(jq -nc --arg d "$desc" --arg t "$t" '{tool_name:$t,tool_input:{description:$d,pattern:$d}}')
    out=$(emit "$json")
    printf '%s' "$out" | iconv -f UTF-8 -t UTF-8 >/dev/null
  done
}
