#!/usr/bin/env bats
# aud14-stop-gates — hallazgos de la auditoría independiente del área «stop-gates».
#   P1  DOD-004 acepta cualquier herramienta como comprobación (stop-dod-gate.sh)
#   P1  pr-summary-gate pasa sin revisión LLM válida (curl ausente, vacía, ambigua, «ok» no booleano)
#   P2  pre-commit-review nunca bloquea (ni siquiera con un secreto staged)
#   P2  pre-commit-review confunde un error de git con «nada staged»
#   P2  el pre-commit generado por install-git-hooks.sh ignora el código de salida de la revisión
#
# Los hooks se resuelven en AUD14_HOOKS_DIR (por defecto .claude/hooks del repo), para poder
# ejercitar también una copia parcheada. Todo en directorios temporales: ni red externa ni ~/.savia.

ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
HOOKS="${AUD14_HOOKS_DIR:-$ROOT/.claude/hooks}"
MOCK="$ROOT/tests/fixtures/hook-net-mock/server.py"

setup() {
  TMP="$(mktemp -d)"
  export TMPDIR="$TMP/tmp"; mkdir -p "$TMPDIR"
  export SAVIA_DOD_GATE=on SAVIA_DOD_GATE_LOG_DIR="$TMP/log"
  : > "$TMP/pids"
}

teardown() {
  local pid
  while read -r pid; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
  done < "$TMP/pids"
  rm -rf "$TMP"
}

# ── DOD-004 ──────────────────────────────────────────────────────────────────
# turn <texto> [spec...]   spec = Herramienta | Bash:<orden> | Bash!:<orden> (resultado con error)
turn() {
  local text="$1"; shift
  local f="$TMP/turn.jsonl"
  python3 - "$f" "$text" "$@" <<'PYEOF'
import json, sys
f, text, specs = sys.argv[1], sys.argv[2], sys.argv[3:]
with open(f, "w") as fh:
    w = lambda o: fh.write(json.dumps(o) + "\n")
    w({"type": "user", "message": {"content": [{"type": "text", "text": "turno anterior"}]}})
    w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": "old", "name": "Bash", "input": {"command": "git status"}}]}})
    w({"type": "user", "message": {"content": [{"type": "text", "text": "nuevo turno"}]}})
    for i, s in enumerate(specs):
        err = "!:" in s
        name, _, cmd = s.partition("!:") if err else s.partition(":")
        inp = {"command": cmd} if cmd else {}
        w({"type": "assistant", "message": {"content": [{"type": "tool_use", "id": f"t{i}", "name": name, "input": inp}]}})
        w({"type": "user", "message": {"content": [{"type": "tool_result", "tool_use_id": f"t{i}", "content": "x", "is_error": err}]}})
    w({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
PYEOF
  echo "$f"
}

dod() {  # dod <transcript>
  printf '{"session_id":"aud14-%s","transcript_path":"%s"}' "$BATS_TEST_NUMBER" "$1" | bash "$HOOKS/stop-dod-gate.sh"
}

@test "DOD-004 P1: una herramienta ajena (echo) no cuenta como comprobación" {
  run dod "$(turn "La CI está en marcha." "Bash:echo todo ok")"
  [[ "$output" == *DOD-004* ]]
}

@test "DOD-004 P1: true, sleep y printf tampoco" {
  local c
  for c in "true" "sleep 1" "printf listo" ": nada"; do
    rm -f "$TMPDIR"/stop-dod-gate-*.turn
    run dod "$(turn "Está listo para fusionar." "Bash:$c")"
    [[ "$output" == *DOD-004* ]] || { echo "pasó con: $c"; false; }
  done
}

@test "DOD-004 P1: una orden Bash sin contenido (sin command) no cuenta" {
  run dod "$(turn "Sigo esperando a la CI." "Bash")"
  [[ "$output" == *DOD-004* ]]
}

@test "DOD-004 P1: echo que nombra git no cuenta, git real encadenado sí" {
  run dod "$(turn "La CI está en marcha." 'Bash:echo git status')"
  [[ "$output" == *DOD-004* ]]
  rm -f "$TMPDIR"/stop-dod-gate-*.turn
  run dod "$(turn "La CI está en marcha." 'Bash:echo hola; git status')"
  [[ "$output" != *DOD-004* ]]
}

@test "DOD-004 P1: una comprobación fallida (is_error) no cuenta" {
  run dod "$(turn "La CI está en marcha." "Bash!:git status")"
  [[ "$output" == *DOD-004* ]]
}

@test "DOD-004 positivo: git, gh, ls o una lectura exitosa sí cuentan" {
  local s
  for s in "Bash:git -C /x log -1" "Bash:gh pr view 1" "Bash:ls /tmp" "Read" "Grep"; do
    rm -f "$TMPDIR"/stop-dod-gate-*.turn
    run dod "$(turn "La CI está en marcha." "$s")"
    [[ "$output" != *DOD-004* ]] || { echo "bloqueó con: $s"; false; }
  done
}

# ── pr-summary-gate ──────────────────────────────────────────────────────────
pr_setup() {
  export CLAUDE_PROJECT_DIR="$TMP/proj"; mkdir -p "$CLAUDE_PROJECT_DIR"
  export CLAUDE_TOOL_INPUT='gh pr create --draft --title "x"'
  export MOCK_LOG="$TMP/requests.log"
  unset PR_SUMMARY_LLM_TIMEOUT SAVIA_HOOK_PROFILE 2>/dev/null || true
  printf '## Qué hace este PR (en lenguaje no técnico)\n\nEl arranque ya no se queda esperando.\n' \
    > "$CLAUDE_PROJECT_DIR/.pr-summary.md"
}

start_mock() {
  python3 "$MOCK" ok "$TMP/port" >/dev/null 2>&1 &
  echo "$!" >> "$TMP/pids"
  local i
  for i in $(seq 1 50); do
    [[ -s "$TMP/port" ]] && { cat "$TMP/port"; return 0; }
    sleep 0.1
  done
  return 1
}

@test "pr-summary P1: sin curl el gate bloquea (no omite la revisión)" {
  pr_setup
  mkdir "$TMP/bin"
  local f
  for f in /usr/bin/*; do
    [[ "$(basename "$f")" == curl ]] && continue
    ln -s "$f" "$TMP/bin/" 2>/dev/null || true
  done
  PATH="$TMP/bin" run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *BLOQUEADO* ]]
}

@test "pr-summary P1: respuesta del proxy vacía (sin contenido) bloquea" {
  pr_setup
  export MOCK_BODY='{}'
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(start_mock)"
  run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *BLOQUEADO* ]]
}

@test "pr-summary P1: «ok» no booleano (cadena \"false\") no se toma por aprobado" {
  pr_setup
  export MOCK_BODY='{"content":[{"type":"text","text":"{\"ok\": \"false\", \"reason\": \"mal\"}"}]}'
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(start_mock)"
  run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 2 ]
}

@test "pr-summary P1: «ok» ausente en el JSON bloquea" {
  pr_setup
  export MOCK_BODY='{"content":[{"type":"text","text":"{\"reason\": \"nada\"}"}]}'
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(start_mock)"
  run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 2 ]
}

@test "pr-summary P1: sección narrativa vacía bloquea aunque el LLM diga ok" {
  pr_setup
  printf '## Qué hace este PR (en lenguaje no técnico)\n\n   \n\n## Otra sección\n\ntexto\n' \
    > "$CLAUDE_PROJECT_DIR/.pr-summary.md"
  export MOCK_BODY='{"content":[{"type":"text","text":"{\"ok\": true}"}]}'
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(start_mock)"
  run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 2 ]
  [[ "$output" == *vac* ]]
}

@test "pr-summary positivo: LLM con ok:true booleano y sección con texto pasa" {
  pr_setup
  export MOCK_BODY='{"content":[{"type":"text","text":"{\"ok\": true}"}]}'
  export ANTHROPIC_BASE_URL="http://127.0.0.1:$(start_mock)"
  run bash "$HOOKS/pr-summary-gate.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PR summary OK"* ]]
}

# ── pre-commit-review ────────────────────────────────────────────────────────
pc_setup() {
  REPO="$TMP/repo"; git init -q "$REPO"
  git -C "$REPO" config user.email t@example.invalid; git -C "$REPO" config user.name t
  mkdir -p "$REPO/docs/rules/domain"
  echo "# reglas" > "$REPO/docs/rules/domain/code-review-rules.md"
  export CLAUDE_PROJECT_DIR="$REPO"
}

pc_run() {  # pc_run [stdin]
  cd "$REPO" || return 1
  printf '%s' "${1:-}" | bash "$HOOKS/pre-commit-review.sh"
}

@test "pre-commit-review P2: un secreto staged bloquea (exit 2)" {
  pc_setup
  printf 'password = "supersecreto123"\n' > "$REPO/cfg.py"
  git -C "$REPO" add cfg.py
  run pc_run
  [ "$status" -eq 2 ]
  [[ "$output" == *"secret"* && "$output" == *FAILED* ]]
}

@test "pre-commit-review P2: con stop_hook_active no vuelve a bloquear (sin bucle)" {
  pc_setup
  printf 'password = "supersecreto123"\n' > "$REPO/cfg.py"
  git -C "$REPO" add cfg.py
  run pc_run '{"stop_hook_active": true}'
  [ "$status" -eq 0 ]
  [[ "$output" == *FAILED* ]]
}

@test "pre-commit-review negativo: un aviso de calidad (TODO, print) sigue sin bloquear" {
  pc_setup
  printf 'print("hola")\n# TODO limpiar\n' > "$REPO/a.py"
  git -C "$REPO" add a.py
  run pc_run
  [ "$status" -eq 0 ]
  [[ "$output" == *FAILED* ]]
}

@test "pre-commit-review positivo: fichero limpio pasa" {
  pc_setup
  printf 'x = 1\n' > "$REPO/ok.py"
  git -C "$REPO" add ok.py
  run pc_run
  [ "$status" -eq 0 ]
  [[ "$output" == *PASSED* ]]
}

@test "pre-commit-review P2: git que falla (índice corrupto) no se toma por «nada staged»" {
  pc_setup
  printf 'x = 1\n' > "$REPO/ok.py"
  git -C "$REPO" add ok.py
  printf 'basura que no es un indice' > "$REPO/.git/index"
  run pc_run
  [ "$status" -eq 2 ]
  [[ "$output" == *"git"* && "$output" == *"staged"* ]]
}

@test "pre-commit-review edge: fuera de un repositorio no hay nada que revisar (exit 0)" {
  pc_setup
  mkdir "$TMP/sin-repo"; cd "$TMP/sin-repo"
  export GIT_CEILING_DIRECTORIES="$TMP"
  run bash "$HOOKS/pre-commit-review.sh" </dev/null
  [ "$status" -eq 0 ]
}

# ── pre-commit generado por install-git-hooks.sh ────────────────────────────
@test "install-git-hooks P2: el pre-commit generado aborta el commit si la revisión sale con error" {
  local L="$TMP/legacy"
  git init -q -b agent/x "$L"
  mkdir -p "$L/scripts" "$L/.claude/hooks"
  cp "$ROOT/scripts/install-git-hooks.sh" "$L/scripts/"
  printf '#!/bin/bash\nexit 2\n' > "$L/.claude/hooks/pre-commit-review.sh"
  printf '#!/bin/bash\necho llamado > "%s/quality-gate-ran"\nexit 0\n' "$TMP" > "$L/.claude/hooks/stop-quality-gate.sh"
  chmod +x "$L/.claude/hooks/"*.sh
  bash "$L/scripts/install-git-hooks.sh" >/dev/null
  cd "$L"
  run "$L/.git/hooks/pre-commit"
  [ "$status" -ne 0 ]
}
