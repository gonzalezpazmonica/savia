#!/usr/bin/env bats
# Revisión Codex #1698 (fusion5): P1 timeout ausente, P1 código de salida del gate, P2 tope Base64.
# Ref: .claude/hooks/lib/safe-env.sh, data-sovereignty-gate.sh, .opencode/plugins/guards/data-sovereignty-gate.ts

setup() {
  REPO_ROOT="${SAVIA_TEST_ROOT:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}"
  HOOKS="$REPO_ROOT/.claude/hooks"
  GATE="$HOOKS/data-sovereignty-gate.sh"
  export SAVIA_SHIELD_PORT=1 SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED SAVIA_TRUSTED_BIN_DIRS
  TB="$BATS_TEST_TMPDIR/tb"
  mkdir -p "$TB"
  local b p
  for b in bash sh cat jq git python3 sed grep awk env dirname basename head tail tr wc sort mkdir date id uname cut readlink realpath printf base64 curl; do
    p="$(command -v "$b" 2>/dev/null)" && ln -sf "$p" "$TB/$b"
  done
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/output" "$WS/scripts"
  export CLAUDE_PROJECT_DIR="$WS"
}

# Directorio de confianza SIN timeout (macOS sin coreutils, Homebrew excluido por escribible).
run_sin_timeout() { # hook json
  run env PATH="$TB" SAVIA_TRUSTED_BIN_DIRS="$TB" "$TB/bash" -c 'printf "%s" "$2" | bash "$1"' _ "$HOOKS/$1.sh" "$2"
}

@test "sin timeout de confianza: agent-git-discipline sigue bloqueando (no lee stdin vacío)" {
  [ ! -e "$TB/timeout" ]
  run_sin_timeout agent-git-discipline '{"tool_input":{"command":"git reset --hard HEAD~3"}}'
  [ "$status" -eq 2 ]
}

@test "sin timeout de confianza: block-credential-leak sigue bloqueando" {
  tok="gh""p_$(printf 'a%.0s' $(seq 1 36))"
  run_sin_timeout block-credential-leak "{\"tool_input\":{\"command\":\"echo $tok > x\"}}"
  [ "$status" -eq 2 ]
}

@test "safe-env define un timeout de reserva si no hay uno de confianza" {
  run env PATH="$TB" SAVIA_TRUSTED_BIN_DIRS="$TB" "$TB/bash" -c 'source "$1"; savia_safe_path; printf hola | timeout 3 cat' _ "$HOOKS/lib/safe-env.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "hola" ]
}

@test "el timeout de reserva propaga el código de salida del programa" {
  run env PATH="$TB" SAVIA_TRUSTED_BIN_DIRS="$TB" "$TB/bash" -c 'source "$1"; savia_safe_path; timeout -s KILL 3 sh -c "exit 7"' _ "$HOOKS/lib/safe-env.sh"
  [ "$status" -eq 7 ]
}

# ── código de salida del clasificador y del decisor ──
fake_pair() { # <json clasificador> <rc clasificador> <json decisor> <rc decisor>
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\nexit %s\n' "$1" "$2" > "$WS/scripts/sovereignty-classify.sh"
  printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "%%s" %q\nexit %s\n' "$3" "$4" > "$WS/scripts/sovereignty-decide.sh"
  chmod +x "$WS/scripts/sovereignty-classify.sh" "$WS/scripts/sovereignty-decide.sh"
}
gate_long() {
  local txt="Texto de prueba lo bastante largo para que el clasificador se consulte, sin secretos dentro."
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Write","tool_input":{"file_path":sys.argv[1],"content":sys.argv[2]}}))' "$WS/docs/x.md" "$txt" | bash "$GATE"
}
CLS='{"label":"public","confidence":0.65,"deterministic_matches":[]}'

@test "gate bash (control): clasificador y decisor con rc 0 y ALLOW permiten" {
  fake_pair "$CLS" 0 '{"action":"ALLOW","reason":"ok","label":"public","confidence":0.65,"hard_block":false}' 0
  run gate_long
  [ "$status" -eq 0 ]
}

@test "gate bash: clasificador con JSON válido pero rc 1 bloquea" {
  fake_pair "$CLS" 1 '{"action":"ALLOW","reason":"ok","label":"public","confidence":0.65,"hard_block":false}' 0
  run gate_long
  [ "$status" -eq 2 ]
}

@test "gate bash: decisor que imprime ALLOW y sale con rc 3 bloquea" {
  fake_pair "$CLS" 0 '{"action":"ALLOW","reason":"ok","label":"public","confidence":0.65,"hard_block":false}' 3
  run gate_long
  [ "$status" -eq 2 ]
}

@test "gate bash: decisor que imprime ALLOW y sale con rc 1 bloquea" {
  fake_pair "$CLS" 0 '{"action":"ALLOW","reason":"ok","label":"public","confidence":0.65,"hard_block":false}' 1
  run gate_long
  [ "$status" -eq 2 ]
}

@test "gate TS: exige código de salida 0 del clasificador y coherencia del decisor" {
  run grep -nE 'cls\.code !== 0' "$REPO_ROOT/.opencode/plugins/guards/data-sovereignty-gate.ts"
  [ "$status" -eq 0 ]
  run grep -nE 'dec\.code' "$REPO_ROOT/.opencode/plugins/guards/data-sovereignty-gate.ts"
  [ "$status" -eq 0 ]
}

# ── tope de bloques Base64 ──
@test "base64: más bloques que el tope de la ruta Python bloquea con base64_too_many_blocks" {
  python3 - "$BATS_TEST_TMPDIR/m.txt" <<'PY'
import sys
open(sys.argv[1], "w").write("\n".join(("A" * 40 + "%08d" % i) for i in range(25000)) + "\n")
PY
  run bash -c 'python3 -c "import json,sys; print(json.dumps({\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":sys.argv[1],\"content\":open(sys.argv[2]).read()}}))" "$1/docs/x.md" "$2" | bash "$3"' _ "$WS" "$BATS_TEST_TMPDIR/m.txt" "$GATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *base64_too_many_blocks* ]]
}

@test "base64 TS: el plugin limita los bloques acumulados" {
  run grep -nE 'B64_MAX_BLOCKS' "$REPO_ROOT/.opencode/plugins/lib/sovereignty-patterns.ts"
  [ "$status" -eq 0 ]
}
