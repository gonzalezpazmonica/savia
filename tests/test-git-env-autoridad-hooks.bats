#!/usr/bin/env bats
# Las variables GIT_* heredadas no cambian la decisión de un hook que bloquea.
# Cada caso: repositorio temporal propio («real») y uno ajeno («otro»).
# Ref: autonomous-safety.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  REAL="$T/real"; OTHER="$T/otro"
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  unset SAVIA_WORKSPACE_DIR OPENCODE_PROJECT_DIR SAVIA_AUTONOMOUS_RUN
  export HOME="$T/home" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  export TMPDIR="$T" SAVIA_HOOK_PROFILE=strict CLAUDE_PROJECT_DIR="$REAL"
  mkdir -p "$HOME" "$REAL/src" "$OTHER/src"
  for r in "$REAL" "$OTHER"; do
    git -C "$r" init -q -b main
    echo base > "$r/base.txt"
    git -C "$r" add -A
    git -C "$r" commit -q -m base
  done
  H="$ROOT/.claude/hooks"
  cd "$REAL"
}

teardown() { cd /; rm -rf "$T"; }

# cmd_event <orden> — evento PreToolUse de Bash.
cmd_event() { python3 -c 'import json,sys;print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]}}))' "$1"; }
foreign() { env GIT_DIR="$OTHER/.git" "$@"; }

@test "tdd-gate: GIT_WORK_TREE heredado no presta los tests de otro repo" {
  echo 'x = 1' > "$OTHER/src/calculo_test.py"
  ev='{"tool_name":"Write","tool_input":{"file_path":"'"$REAL"'/src/calculo.py"}}'
  run bash -c 'printf %s "$1" | GIT_DIR="$2/.git" GIT_WORK_TREE="$2" bash "$3"' _ "$ev" "$OTHER" "$H/tdd-gate.sh"
  [ "$status" -eq 2 ]
}

@test "agent-hook-premerge: GIT_DIR heredado no oculta el secreto en stage" {
  printf 'k=AKIA%s\n' ABCDEFGHIJKLMNOP > src/k.txt
  git add src/k.txt
  run bash -c 'printf %s "$1" | AGENT_HOOKS_MODE=hard-block GIT_DIR="$2/.git" bash "$3"' _ \
    "$(cmd_event 'git merge rama')" "$OTHER" "$H/agent-hook-premerge.sh"
  [ "$status" -eq 2 ]
}

@test "prompt-hook-commit: GIT_DIR heredado no salta la validación del mensaje" {
  echo x > src/a.txt
  git add src/a.txt
  run bash -c 'printf %s "$1" | PROMPT_HOOKS_MODE=hard-block GIT_DIR="$2/.git" bash "$3"' _ \
    "$(cmd_event 'git commit -m "corto"')" "$OTHER" "$H/prompt-hook-commit.sh"
  [ "$status" -eq 2 ]
}

@test "stop-quality-gate: GIT_DIR heredado no oculta el secreto del árbol" {
  echo 'password="abc123"' >> base.txt
  run bash -c 'echo "{}" | GIT_DIR="$1/.git" GIT_WORK_TREE="$1" bash "$2"' _ "$OTHER" "$H/stop-quality-gate.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"block"'* ]]
}

@test "repeat-tool-guard: GIT_DIR heredado no apaga el modo autónomo de agent/*" {
  git switch -q -c agent/x
  mkdir -p scripts
  cp "$ROOT/scripts/repeat-tool-guard.py" scripts/
  ev='{"hook_event_name":"PreToolUse","session_id":"s1","tool_name":"Read","tool_input":{"file_path":"a"}}'
  for i in 1 2 3; do
    run bash -c 'printf %s "$1" | GIT_DIR="$2/.git" bash "$3"' _ "$ev" "$OTHER" "$H/repeat-tool-guard.sh"
  done
  [ "$status" -eq 2 ]
}

@test "dome_guard: GIT_DIR heredado no apaga el modo autónomo de agent/*" {
  git switch -q -c agent/x
  run foreign python3 -I -c '
import importlib.util, sys
s = importlib.util.spec_from_file_location("dg", sys.argv[1])
m = importlib.util.module_from_spec(s); sys.modules["dg"] = m; s.loader.exec_module(m)
print(m.autonomous_run({}, sys.argv[2]))' "$H/lib/dome_guard.py" "$REAL"
  [ "$status" -eq 0 ]
  [ "$output" = True ]
}

@test "stop-dod-gate: GIT_DIR heredado no da por hecha una promesa sin acción" {
  echo sucio >> "$OTHER/base.txt"
  find "$REAL" -exec touch -d '2 hours ago' {} +
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"A partir de ahora lo hare bien."}]}}' > "$T/t.jsonl"
  find "$REAL" -maxdepth 0 -exec touch -d '2 hours ago' {} +
  ev='{"session_id":"s2","transcript_path":"'"$T"'/t.jsonl"}'
  run bash -c 'printf %s "$1" | SAVIA_DOD_GATE_MODE=block SAVIA_DOD_GATE_LOG_DIR="$3/log" GIT_DIR="$2/.git" GIT_WORK_TREE="$2" bash "$4"' \
    _ "$ev" "$OTHER" "$T" "$H/stop-dod-gate.sh"
  [[ "$output" == *'DOD-001'* ]]
}

# sealed_setup — contrato sellado en $REAL, en rama agent/x.
sealed_setup() {
  git switch -q -c agent/x
  mkdir -p .claude/contracts
  echo 'tests/sellado.bats' > .claude/contracts/allowlist.txt
  SEALED='{"tool_name":"Edit","tool_input":{"file_path":"tests/sellado.bats"}}'
}
sealed_guard() { run bash -c 'printf %s "$1" | GIT_DIR="$2/.git" bash "$3"' _ "$SEALED" "$OTHER" "$H/contract-test-guard.sh"; }

@test "contract-test-guard: GIT_DIR heredado no cambia la rama agent/* leída" {
  sealed_setup
  sealed_guard
  [ "$status" -eq 2 ]
}

@test "contract-test-guard: GIT_DIR heredado no presta el [contract-change] de otro repo" {
  sealed_setup
  git -C "$OTHER" switch -q -c agent/y
  git -C "$OTHER" commit -q --allow-empty -m '[contract-change] ajeno'
  sealed_guard
  [ "$status" -eq 2 ]
}

@test "block-project-whitelist: GIT_TEMPLATE_DIR heredado no oculta la publicación de un proyecto" {
  printf 'projects/*\n' > .gitignore
  mkdir -p "$T/plantilla/info"
  cp .gitignore "$T/plantilla/info/exclude"
  ev='{"tool_name":"Edit","tool_input":{"file_path":"'"$REAL"'/.gitignore","old_string":"projects/*","new_string":""}}'
  run bash -c 'printf %s "$1" | GIT_TEMPLATE_DIR="$2" bash "$3"' _ "$ev" "$T/plantilla" "$H/block-project-whitelist.sh"
  [ "$status" -eq 2 ]
}

@test "project-isolation-gate: GIT_WORK_TREE heredado no cambia el workspace sin variables de proyecto" {
  mkdir -p .savia projects/a projects/b
  echo a > .savia/active-project
  unset CLAUDE_PROJECT_DIR SAVIA_ACTIVE_PROJECT SAVIA_ALLOW_CROSS_PROJECT
  ev='{"tool_name":"Read","tool_input":{"file_path":"projects/b/x"}}'
  run bash -c 'printf %s "$1" | GIT_DIR="$2/.git" GIT_WORK_TREE="$2" bash "$3"' _ "$ev" "$OTHER" "$H/project-isolation-gate.sh"
  [ "$status" -eq 2 ]
}

# hook_in_real <hook> <json> [VAR=valor ...] — perfil standard, entorno sin restos del llamador.
hook_in_real() {
  local hook="$H/$1" json="$2"; shift 2
  run env -u CLAUDE_TOOL_INPUT -u SAVIA_CONTRACT_ALLOWLIST -u OPENCODE_PROJECT_DIR "$@" SAVIA_HOOK_PROFILE=standard \
    bash -c 'printf %s "$1" | bash "$2"' _ "$json" "$hook"
}

@test "block-project-whitelist: con y sin GIT_DIR ajeno bloquea reescribir la exclusión de proyectos" {
  printf 'projects/*\n' > .gitignore
  echo 'projects/' > "$OTHER/.git/info/exclude"
  json="{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"$REAL/.gitignore\",\"content\":\"output/\\n\"}}"
  hook_in_real block-project-whitelist.sh "$json"
  [ "$status" -eq 2 ]
  hook_in_real block-project-whitelist.sh "$json" GIT_DIR="$OTHER/.git"
  [ "$status" -eq 2 ]
}

@test "contract-test-guard: con y sin GIT_DIR ajeno bloquea el contrato sellado" {
  sealed_setup
  hook_in_real contract-test-guard.sh "$SEALED"
  [ "$status" -eq 2 ]
  hook_in_real contract-test-guard.sh "$SEALED" GIT_DIR="$OTHER/.git"
  [ "$status" -eq 2 ]
}

@test "project-isolation-gate: GIT_DIR propio con GIT_WORK_TREE ajeno no cambia la raíz" {
  mkdir -p .savia projects/uno projects/dos
  echo uno > .savia/active-project
  json='{"tool_name":"Read","tool_input":{"file_path":"projects/dos/x"}}'
  local sin=(-u CLAUDE_PROJECT_DIR -u SAVIA_WORKSPACE_DIR -u SAVIA_ACTIVE_PROJECT -u SAVIA_ALLOW_CROSS_PROJECT)
  hook_in_real project-isolation-gate.sh "$json" "${sin[@]}"
  [ "$status" -eq 2 ]
  hook_in_real project-isolation-gate.sh "$json" "${sin[@]}" GIT_DIR="$REAL/.git" GIT_WORK_TREE="$OTHER"
  [ "$status" -eq 2 ]
}

# ── Casos límite: GIT_DIR vacío o inexistente no apaga el bloqueo ──
@test "agent-hook-premerge: GIT_DIR vacío (empty) sigue bloqueando el secreto en stage" {
  printf 'k=AKIA%s\n' ABCDEFGHIJKLMNOP > src/k.txt
  git add src/k.txt
  run bash -c 'printf %s "$1" | AGENT_HOOKS_MODE=hard-block GIT_DIR= bash "$2"' _ \
    "$(cmd_event 'git merge rama')" "$H/agent-hook-premerge.sh"
  [ "$status" -eq 2 ]
}

@test "prompt-hook-commit: GIT_DIR inexistente (nonexistent) sigue bloqueando el mensaje inválido" {
  echo x > src/a.txt
  git add src/a.txt
  run bash -c 'printf %s "$1" | PROMPT_HOOKS_MODE=hard-block GIT_DIR="$2" bash "$3"' _ \
    "$(cmd_event 'git commit -m "corto"')" "$T/no-existe" "$H/prompt-hook-commit.sh"
  [ "$status" -eq 2 ]
}

@test "contract-test-guard: GIT_DIR inexistente (nonexistent) sigue bloqueando el contrato sellado" {
  sealed_setup
  hook_in_real contract-test-guard.sh "$SEALED" GIT_DIR="$T/no-existe"
  [ "$status" -eq 2 ]
}

@test "hooks con autoridad: ninguno falla en abierto por perder set -uo pipefail" {
  local f
  for f in agent-hook-premerge block-project-whitelist contract-test-guard project-isolation-gate \
    prompt-hook-commit repeat-tool-guard stop-dod-gate stop-quality-gate tdd-gate; do
    head -n 8 "$H/$f.sh" | grep -q '^set -uo pipefail$'
  done
}
