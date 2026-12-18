#!/usr/bin/env bats
# tests/test-repeat-tool-guard-block.bats — SE-445 S1: guard de repetición bloqueante (AC1, AC2).
# Ref: docs/specs/SE-445-autonomous-execution-safeguards.spec.md

setup() {
  REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FIX="$BATS_TEST_TMPDIR/fix"
  mkdir -p "$FIX/.claude" "$FIX/output"
  ln -s "$REAL_ROOT/scripts" "$FIX/scripts"
  ln -s "$REAL_ROOT/.claude/hooks" "$FIX/.claude/hooks"
  git -C "$FIX" init -q -b main
  git -C "$FIX" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  HOOK="$REAL_ROOT/.claude/hooks/repeat-tool-guard.sh"
  unset SAVIA_LOOP_GUARD SAVIA_LOOP_EXCLUDE SAVIA_LOOP_BLOCK SAVIA_AUTONOMOUS_RUN SAVIA_LOOP_WINDOW_SECONDS
}

on_branch() { git -C "$FIX" switch -q -C "$1"; }

# call <event> <session> <tool> <json-input> [agent_id]
call_ev() {
  local payload
  payload=$(python3 -c '
import json,sys
d={"hook_event_name":sys.argv[1],"session_id":sys.argv[2],"tool_name":sys.argv[3],"tool_input":json.loads(sys.argv[4])}
if len(sys.argv)>5: d["agent_id"]=sys.argv[5]
print(json.dumps(d))' "$@")
  printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$FIX" bash "$HOOK"
}
call() { call_ev PreToolUse "$@"; }

@test "AC1: en agent/x la 3a llamada identica sale con 2; la 2a con 0 y recordatorio" {
  on_branch agent/x
  run call s1 Bash '{"command":"ls /tmp"}'
  [ "$status" -eq 0 ]
  run call s1 Bash '{"command":"ls /tmp"}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"loop-guard"* ]]
  run call s1 Bash '{"command":"ls /tmp"}'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Handback"* ]]
}

@test "AC1: sigue bloqueando la 4a llamada identica" {
  on_branch agent/x
  for i in 1 2; do call s2 Bash '{"command":"ls /tmp"}' >/dev/null 2>&1; done
  run call s2 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 2 ]
  run call s2 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 2 ]
}

@test "AC1: una llamada distinta reinicia la cadena" {
  on_branch agent/x
  call s3 Bash '{"command":"ls /tmp"}' >/dev/null 2>&1
  call s3 Bash '{"command":"ls /tmp"}' >/dev/null 2>&1
  call s3 Bash '{"command":"pwd"}' >/dev/null 2>&1
  run call s3 Bash '{"command":"ls /tmp"}'
  [ "$status" -eq 0 ]
}

@test "AC1: SAVIA_LOOP_EXCLUDE=Bash no bloquea" {
  on_branch agent/x
  export SAVIA_LOOP_EXCLUDE=Bash
  for i in 1 2 3 4 5; do run call s4 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 0 ]; done
}

@test "AC1: el orden de claves de los argumentos no evita el bloqueo" {
  on_branch agent/x
  call s5 Grep '{"pattern":"x","path":"a"}' >/dev/null 2>&1
  call s5 Grep '{"path":"a","pattern":"x"}' >/dev/null 2>&1
  run call s5 Grep '{"pattern":"x","path":"a"}'
  [ "$status" -eq 2 ]
}

@test "AC1: sesiones y subagentes distintos no comparten cadena" {
  on_branch agent/x
  call s6 Bash '{"command":"ls"}' a1 >/dev/null 2>&1
  call s6 Bash '{"command":"ls"}' a2 >/dev/null 2>&1
  run call s6 Bash '{"command":"ls"}' a1
  [ "$status" -eq 0 ]
  run call other Bash '{"command":"ls"}'
  [ "$status" -eq 0 ]
}

@test "AC2: en feature/x humana sin SAVIA_LOOP_GUARD nunca bloquea" {
  on_branch feature/x
  for i in 1 2 3 4 5 6; do run call h1 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 0 ]; done
}

@test "AC2: en main tampoco bloquea" {
  for i in 1 2 3 4; do run call h2 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 0 ]; done
}

@test "AC2: SAVIA_LOOP_GUARD=1 en rama humana no convierte el guard en bloqueante" {
  on_branch feature/x
  export SAVIA_LOOP_GUARD=1
  for i in 1 2 3 4; do run call h3 Bash '{"command":"ls /tmp"}'; [ "$status" -eq 0 ]; done
}

@test "SAVIA_AUTONOMOUS_RUN=1 activa el modo bloqueante fuera de agent/*" {
  on_branch feature/x
  export SAVIA_AUTONOMOUS_RUN=1
  call a1 Bash '{"command":"ls"}' >/dev/null 2>&1
  call a1 Bash '{"command":"ls"}' >/dev/null 2>&1
  run call a1 Bash '{"command":"ls"}'
  [ "$status" -eq 2 ]
}

@test "SAVIA_LOOP_BLOCK=off desactiva el bloqueo en agent/*" {
  on_branch agent/x
  export SAVIA_LOOP_BLOCK=off
  for i in 1 2 3 4; do run call o1 Bash '{"command":"ls"}'; [ "$status" -eq 0 ]; done
}

@test "PostToolUse en agent/* no cuenta ni bloquea (sin doble conteo)" {
  on_branch agent/x
  for i in 1 2 3 4; do
    run call_ev PostToolUse p1 Bash '{"command":"ls"}'
    [ "$status" -eq 0 ]
  done
  run call p1 Bash '{"command":"ls"}'
  [ "$status" -eq 0 ]
}

@test "stdout limpio: el hook no escribe en stdout (OpenCode trata stdout no JSON como bloqueo)" {
  on_branch agent/x
  call so Bash '{"command":"ls"}' >/dev/null 2>&1
  out=$(call so Bash '{"command":"ls"}' 2>/dev/null)
  [ -z "$out" ]
}

@test "una cadena vieja (fuera de ventana) no cuenta como consecutiva" {
  on_branch agent/x
  export SAVIA_LOOP_WINDOW_SECONDS=1
  call w1 Bash '{"command":"ls"}' >/dev/null 2>&1
  call w1 Bash '{"command":"ls"}' >/dev/null 2>&1
  sleep 2
  run call w1 Bash '{"command":"ls"}'
  [ "$status" -eq 0 ]
}

@test "OpenCode manda tool_name en minusculas: SAVIA_LOOP_EXCLUDE=Bash tambien exime" {
  on_branch agent/x
  export SAVIA_LOOP_EXCLUDE=Bash
  for i in 1 2 3 4; do run call ox bash '{"command":"ls"}'; [ "$status" -eq 0 ]; done
}

@test "P2-1: description, espacios y timeout no esquivan la cadena en Bash" {
  export SAVIA_AUTONOMOUS_RUN=1
  run call s Bash '{"command":"ls /tmp","description":"a"}'
  [ "$status" -eq 0 ]
  run call s Bash '{"command":"ls  /tmp","description":"b"}'
  [ "$status" -eq 0 ]
  run call s Bash '{"command":"ls /tmp ","timeout":5000}'
  [ "$status" -eq 2 ]
}

@test "solo Bash normaliza espacios: en otra herramienta 'x  y' y 'x y' son llamadas distintas" {
  on_branch agent/x
  call n1 Edit '{"command":"x  y"}' >/dev/null 2>&1
  call n1 Edit '{"command":"x y"}' >/dev/null 2>&1
  run call n1 Edit '{"command":"x  y"}'
  [ "$status" -eq 0 ]
  # control: con argumentos literalmente iguales la 3a si bloquea
  call n2 Edit '{"command":"x  y"}' >/dev/null 2>&1
  call n2 Edit '{"command":"x  y"}' >/dev/null 2>&1
  run call n2 Edit '{"command":"x  y"}'
  [ "$status" -eq 2 ]
}

# AUD14: el guard bloqueante no puede fallar abierto en modo autónomo.
@test "AUD14: en agent/x sin entrada (stdin vacío) bloquea con 2" {
  on_branch agent/x
  run bash -c 'CLAUDE_PROJECT_DIR="$1" bash "$2" </dev/null' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
  [[ "$output" == *"loop-guard"* ]]
}

@test "AUD14: en agent/x con JSON inválido bloquea con 2" {
  on_branch agent/x
  run bash -c 'printf "%s" "{\"hook_event_name\":\"PreToolUse\", roto" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: en agent/x PreToolUse sin herramienta identificable bloquea con 2" {
  on_branch agent/x
  run bash -c 'printf "%s" "{\"hook_event_name\":\"PreToolUse\",\"session_id\":\"s\"}" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: en agent/x PreToolUse sin helper bloquea con 2" {
  on_branch agent/x
  unlink "$FIX/scripts"; mkdir -p "$FIX/scripts"
  run bash -c 'printf "%s" "{\"hook_event_name\":\"PreToolUse\",\"session_id\":\"s\",\"tool_name\":\"Bash\",\"tool_input\":{}}" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: fuera de modo autónomo, stdin vacío sigue permitiendo" {
  run bash -c 'CLAUDE_PROJECT_DIR="$1" bash "$2" </dev/null' _ "$FIX" "$HOOK"
  [ "$status" -eq 0 ]
}

@test "AUD14: SAVIA_LOOP_BLOCK=off permite stdin vacío en agent/x" {
  on_branch agent/x
  run bash -c 'SAVIA_LOOP_BLOCK=off CLAUDE_PROJECT_DIR="$1" bash "$2" </dev/null' _ "$FIX" "$HOOK"
  [ "$status" -eq 0 ]
}

@test "AUD14: en agent/x entrada no-JSON sin literal PreToolUse bloquea con 2" {
  on_branch agent/x
  run bash -c 'printf "%s" "no-json" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: en agent/x JSON valido sin hook_event_name bloquea con 2" {
  on_branch agent/x
  run bash -c 'printf "%s" "{\"tool_name\":\"Bash\",\"tool_input\":{}}" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: en agent/x evento escondido en un valor no evade (Pre real con literal PostToolUse previo)" {
  on_branch agent/x
  run bash -c 'printf "%s" "{\"x\":\"\\\"hook_event_name\\\":\\\"PostToolUse\\\"\",\"hook_event_name\":\"PreToolUse\"}" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: fuera de modo autonomo, no-JSON sigue permitiendo" {
  run bash -c 'printf "%s" "no-json" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 0 ]
}

# Copilot CLI registra el guard en postToolUse con entrada camelCase y sin hook_event_name:
# es un evento post-hoc y nunca debe bloquear, tampoco en agent/*.
@test "AUD14: en agent/x la entrada postToolUse de Copilot (sin hook_event_name) sale con 0" {
  on_branch agent/x
  run bash -c 'python3 -c "import json;print(json.dumps({\"timestamp\":1,\"cwd\":\"/x\",\"toolName\":\"bash\",\"toolArgs\":json.dumps({\"command\":\"ls\"}),\"toolResult\":{\"resultType\":\"success\"}}))" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 0 ]
  [[ "$output" != *"BLOQUEADO"* ]]
}

@test "AUD14: en agent/x la entrada de Copilot con SAVIA_AUTONOMOUS_RUN=1 tambien sale con 0" {
  run bash -c 'python3 -c "import json;print(json.dumps({\"toolName\":\"bash\",\"toolArgs\":\"{}\",\"toolResult\":{\"resultType\":\"success\"}}))" | SAVIA_AUTONOMOUS_RUN=1 CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 0 ]
}

@test "AUD14: en agent/x una entrada con toolName pero sin toolResult ni evento sigue bloqueando" {
  on_branch agent/x
  run bash -c 'printf "%s" "{\"toolName\":\"bash\",\"toolArgs\":\"{}\"}" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}

@test "AUD14: en agent/x un PreToolUse con campos de Copilot sigue bloqueando la 3a repeticion" {
  on_branch agent/x
  for i in 1 2; do call s9 Bash '{"command":"ls"}' >/dev/null 2>&1; done
  run bash -c 'python3 -c "import json;print(json.dumps({\"hook_event_name\":\"PreToolUse\",\"session_id\":\"s9\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls\"},\"toolResult\":{}}))" | CLAUDE_PROJECT_DIR="$1" bash "$2"' _ "$FIX" "$HOOK"
  [ "$status" -eq 2 ]
}
