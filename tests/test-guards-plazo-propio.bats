#!/usr/bin/env bats
# Ref: revisión de 95ae906, P2: el plazo propio de lib/analysis-deadline.sh se saltaba fijando
# SAVIA_DEADLINE_CHILD en el entorno, y sin el `timeout` de GNU no había plazo.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="${SIGPIPE_HOOKS_DIR:-$ROOT/.claude/hooks}"
CUATRO="permission-mode-gate responsibility-judge validate-layer-contract block-gitignored-references"

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  unset SAVIA_TRUSTED_BIN_DIRS RESPONSIBILITY_JUDGE_ENABLED SAVIA_DEADLINE_CHILD
  export SAVIA_PERMISSION_MODE=read-only
}

teardown() { cd "$ROOT" || return 1; }

# entrada HOOK → in.json inofensivo para ese hook.
entrada() {
  if [[ $1 == permission-mode-gate ]]; then
    printf '{"tool_name":"Bash","tool_input":{"command":"git status"}}'
  else
    printf '{"tool_name":"Write","tool_input":{"file_path":"%s/scripts/n.sh","content":"limpio"}}' "$WS"
  fi > "$BATS_TEST_TMPDIR/in.json"
}

# lento DIR → python3 y jq que tardan 6 s. `python3 -I` es el vigilante y va directo.
lento() {
  local t real
  mkdir -p "$1"
  for t in python3 jq; do
    real=$(command -v "$t")
    rm -f "$1/$t"
    printf '#!/bin/sh\n[ "$1" = "-I" ] || sleep 6\nexec %s "$@"\n' "$real" > "$1/$t"
    chmod +x "$1/$t"
  done
}

# sin_timeout DIR [FUERA] → PATH con lo que usan los hooks, sin `timeout` ni FUERA.
sin_timeout() {
  local t
  mkdir -p "$1"
  for t in bash sh cat python3 grep sed awk tr head tail sort dirname basename mkdir date git jq env wc cut sleep realpath readlink uname; do
    [[ $t == "${2:-}" ]] || ln -sf "$(command -v "$t")" "$1/$t"
  done
}

# decide ESTADO TEXTO → los cuatro hooks, con el PATH sin timeout de $b, dan ESTADO y dicen TEXTO.
decide() {
  local h fallos="" real
  real=$(command -v timeout)
  for h in $CUATRO; do
    entrada "$h"
    SAVIA_TRUSTED_BIN_DIRS="$b" PATH="$b" run "$real" 5 "$b/bash" "$HOOKS/$h.sh" < "$BATS_TEST_TMPDIR/in.json"
    [[ $status -eq $1 && $output == *"$2"* ]] || fallos+=" $h:$status:$output"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "plazo: SAVIA_DEADLINE_CHILD en el entorno no lo salta" {
  local b="$BATS_TEST_TMPDIR/lento" h fallos=""
  lento "$b"
  for h in $CUATRO; do
    entrada "$h"
    SAVIA_DEADLINE_CHILD="$HOOKS/$h.sh" SAVIA_TRUSTED_BIN_DIRS="$b:/usr/bin:/bin" PATH="$b:$PATH" \
      run timeout 5 bash "$HOOKS/$h.sh" < "$BATS_TEST_TMPDIR/in.json"
    [[ $status -eq 2 && $output == *"no se pudo analizar"* ]] || fallos+=" $h:$status"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "plazo: sin timeout vigila python3 y corta el análisis lento" {
  local b="$BATS_TEST_TMPDIR/bin"
  sin_timeout "$b"
  lento "$b"
  decide 2 "no se pudo analizar"
}

@test "plazo control: sin timeout, lo inofensivo pasa" {
  local b="$BATS_TEST_TMPDIR/bin"
  sin_timeout "$b"
  decide 0 ""
}

@test "plazo: sin timeout ni python3 bloquea y lo dice" {
  local b="$BATS_TEST_TMPDIR/bin"
  sin_timeout "$b" python3
  decide 2 "sin timeout ni python3"
}

@test "plazo: un vigilante que no arranca bloquea" {
  local b="$BATS_TEST_TMPDIR/bin"
  sin_timeout "$b"
  rm -f "$b/python3"
  printf '#!/bin/sh\n[ "$1" = "-I" ] && exit 1\nexec %s "$@"\n' "$(command -v python3)" > "$b/python3"
  chmod +x "$b/python3"
  decide 2 "terminó con error"
}
