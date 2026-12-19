#!/usr/bin/env bats
# Escape de datos no confiables en session-init.sh (auditoría Codex, hallazgos 3 y 5).
#   P1: SAVIA_NIDO y la ruta del workspace se escriben en CLAUDE_ENV_FILE sin escape.
#   P2: la salida JSON se construye a mano e incorpora `task` del registro sin escape.
# Fixtures en mktemp bajo TMPDIR (exporta TMPDIR a un disco si /tmp es tmpfs sin inodos).

HOOK=".claude/hooks/session-init.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$(pwd)"
  FIX="$(mktemp -d "${TMPDIR:-/tmp}/session-init-escape.XXXXXX")"
  export HOME="$FIX/home"
  mkdir -p "$HOME/.savia/nidos"
  export CLAUDE_PROJECT_DIR="$REPO"
  export SAVIA_PROBE_STATE="$FIX/probes.state"
  export OLLAMA_URL="http://127.0.0.1:1"
  export SAVIA_SHIELD_PORT=1 SAVIA_SHIELD_PROXY_PORT=1
  ENVF="$FIX/env.sh"
  : > "$ENVF"
  export CLAUDE_ENV_FILE="$ENVF"
}

teardown() {
  [[ -n "${FIX:-}" && "$FIX" == */session-init-escape.* ]] && command rm -rf "$FIX"
}

# Los nidos reales son worktrees git: sin repo el hook cae en su trampa ERR antes de exportar.
run_in_nido() { # run_in_nido NOMBRE [RAMA]
  local d="$HOME/.savia/nidos/$1"
  mkdir -p "$d"
  git -C "$d" init -q -b "${2:-main}" 2>/dev/null
  OUT=$(cd "$d" && bash "$REPO/$HOOK" </dev/null 2>/dev/null || true)
}

@test "P1: nido malicioso no ejecuta nada al hacer source del fichero de entorno" {
  run_in_nido "x; touch pwn #"
  ( cd "$FIX" && source "$ENVF" ) >/dev/null 2>&1 || true
  [ ! -e "$FIX/pwn" ]
}

@test "P1: nido malicioso no se exporta (fail-closed) y el arranque sigue emitiendo JSON" {
  run_in_nido "x; touch pwn #"
  run grep -q 'SAVIA_NIDO' "$ENVF"
  [ "$status" -ne 0 ]
  echo "$OUT" | jq -e '.hookSpecificOutput.hookEventName == "SessionStart"'
}

@test "P1: nido con subshell \$(...) tampoco ejecuta" {
  run_in_nido "\$(touch pwn2)"
  ( cd "$FIX" && source "$ENVF" ) >/dev/null 2>&1 || true
  [ ! -e "$FIX/pwn2" ]
}

@test "P1: nido normal se sigue exportando igual" {
  run_in_nido "mi-nido_1.2"
  grep -qx 'export SAVIA_NIDO=mi-nido_1.2' "$ENVF"
  echo "$OUT" | jq -e '.hookSpecificOutput.additionalContext | contains("Nido: mi-nido_1.2")'
}

@test "P1: ruta del workspace con metacaracteres no ejecuta al hacer source" {
  local ws="$FIX/ws; touch $FIX/pwn3 #"
  mkdir -p "$ws/docs/learning-proposals"
  echo "lifecycle: active" > "$ws/docs/learning-proposals/x.md"
  export CLAUDE_PROJECT_DIR="$ws"
  OUT=$(cd "$FIX" && bash "$REPO/$HOOK" </dev/null 2>/dev/null || true)
  grep -q '^export PM_WORKSPACE_ROOT=' "$ENVF"
  ( cd "$FIX" && source "$ENVF" ) >/dev/null 2>&1 || true
  [ ! -e "$FIX/pwn3" ]
}

@test "P1: ruta del workspace normal queda recuperable tal cual tras source" {
  OUT=$(cd "$FIX" && bash "$REPO/$HOOK" </dev/null 2>/dev/null || true)
  run bash -c 'source "$1"; printf %s "$PM_WORKSPACE_ROOT"' _ "$ENVF"
  [ "$output" = "$REPO" ]
}

seed_session() { # seed_session TASK_JSON_STRING
  local now; now=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  jq -cn --arg t "$1" --arg now "$now" \
    '{session_id:"s-1",nido:"n",branch:"b",task:$t,status:"active",heartbeat_at:$now}' \
    > "$HOME/.savia/active-sessions.jsonl"
}

@test "P2: rama con comillas dentro de un nido produce JSON valido" {
  run_in_nido "nido-ok" 'rama"con-comilla'
  echo "$OUT" | jq -e '.hookSpecificOutput.additionalContext | contains("rama\"con-comilla")'
}

# Test de contrato (pasa tambien en main): la lista de sesiones se añade a ITEMS despues
# de construir CTX, asi que `task` no llega a la salida. Si alguien cablea el item, el
# JSON debe seguir siendo valido y este test avisa de que el contenido ya aparece.
@test "P2 contrato: task del registro no llega al contexto y el JSON es valido" {
  seed_session $'tarea "con comillas"\nsegunda linea \\ y barra'
  OUT=$(cd "$FIX" && bash "$REPO/$HOOK" </dev/null 2>/dev/null || true)
  echo "$OUT" | jq -e . >/dev/null
  run bash -c 'printf %s "$1" | jq -r ".hookSpecificOutput.additionalContext" | grep -c "segunda linea"' _ "$OUT"
  [ "$output" = "0" ]
}

@test "P2: nido con nombre invalido no llega al contexto del modelo" {
  run_in_nido "x; touch pwn #"
  run bash -c 'printf %s "$1" | jq -r ".hookSpecificOutput.additionalContext" | grep -c "touch pwn"' _ "$OUT"
  [ "$output" = "0" ]
}

@test "P2: el test no fija rutas personales (portable entre maquinas)" {
  local home_dir="/ho""me/"
  run grep -n "$home_dir" "$BATS_TEST_DIRNAME/test-session-init-escape.bats"
  [ "$status" -ne 0 ]
}

@test "P2: contexto base sin sesiones sigue presente con el mismo formato" {
  OUT=$(cd "$FIX" && bash "$REPO/$HOOK" </dev/null 2>/dev/null || true)
  echo "$OUT" | jq -e '.hookSpecificOutput.additionalContext | startswith("Savia Init:\n- ")'
}
