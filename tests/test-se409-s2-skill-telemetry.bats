#!/usr/bin/env bats
# Ref: docs/specs/SE-409-experience-to-skill-loop.spec.md — S2, AC4
# live-progress-hook anota el uso de skills para la retirada por desuso.

HOOK=".claude/hooks/live-progress-hook.sh"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d "$BATS_TEST_TMPDIR/ws.XXXXXX")"
  mkdir -p "$T/.claude/hooks" "$T/scripts" "$T/home/.savia"
  cp -r "$REPO/.claude/hooks/lib" "$T/.claude/hooks/lib"
  cp "$REPO/$HOOK" "$T/.claude/hooks/"
  cp "$REPO/scripts/skill-usage-tracker.py" "$T/scripts/"
  [ ! -d "$REPO/scripts/lib" ] || cp -r "$REPO/scripts/lib" "$T/scripts/lib"
  export HOME="$T/home" CLAUDE_PROJECT_DIR="$T"
  REG="$T/data/skill-invocations.jsonl"
}

lanzar() {
  printf '%s' "$1" | bash "$T/.claude/hooks/live-progress-hook.sh"
}

@test "una llamada a Skill deja una entrada con nombre y sesión" {
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
  [ "$status" -eq 0 ]
  [ "$(jq -r '.skill + "|" + .session_id' "$REG")" = "codegraph|s-1" ]
}

@test "otra herramienta o una skill sin nombre no dejan entrada" {
  run lanzar '{"tool_name":"Read","session_id":"s-1","tool_input":{"file_path":"/x"}}'
  [ "$status" -eq 0 ]
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{}}'
  [ "$status" -eq 0 ]
  [ ! -s "$REG" ]
}

teardown() { rm -rf "${T:?}"; }

# El anotador real, con una pausa entre leer y escribir: sin cerrojo, los tres
# procesos leen el mismo estado y se pisan siempre. 3 × 0,4 s cabe en los 2 s de flock.
anotador_lento() {
  mv "$T/scripts/skill-usage-tracker.py" "$T/scripts/tracker_real.py"
  cat > "$T/scripts/skill-usage-tracker.py" <<'PY'
import time
import tracker_real as real
load = real._load_jsonl
def slow(path):
    records = load(path)
    time.sleep(0.4)
    return records
real._load_jsonl = slow
real.main()
PY
}

@test "llamadas simultáneas no pierden entradas" {
  anotador_lento
  for i in 1 2 3; do
    lanzar "{\"tool_name\":\"Skill\",\"session_id\":\"s-$i\",\"tool_input\":{\"skill\":\"caveman\"}}" &
  done
  wait
  [ "$(jq -r .session_id "$REG" | sort -u | wc -l)" -eq 3 ]
}

@test "el hook mantiene set -uo pipefail" {
  grep -q '^set -uo pipefail' "$REPO/$HOOK"
}

@test "negative: missing tracker, el hook sale con 0 y no crea registro" {
  mv "$T/scripts/skill-usage-tracker.py" "$T/tracker.away"
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$REG" ]
}

@test "edge: empty stdin e invalid JSON no dejan registro" {
  run lanzar ''
  [ "$status" -eq 0 ]
  run lanzar 'no es json'
  [ "$status" -eq 0 ]
  [ ! -s "$REG" ]
}

@test "edge: tool_input null en Skill no deja registro" {
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":null}'
  [ "$status" -eq 0 ]
  [ ! -s "$REG" ]
}

@test "negative: un data/ que no se puede crear no rompe la herramienta" {
  : > "$T/data"
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$REG" ]
}

ranking() {
  (cd "$T" && bash "$REPO/scripts/skill-feedback-rank.sh")
}

@test "el ranking no falla con las líneas del hook y no las puntúa" {
  for i in 1 2 3; do
    lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
  done
  run ranking
  [ "$status" -eq 0 ]
  [[ "$output" != *"ERROR"* ]]
  [[ "$output" == *"No scored invocations"* ]]
  [[ "$output" != *"weak"* ]]
}

@test "el ranking puntúa solo las entradas con outcome, mezcladas con las del hook" {
  for i in 1 2 3; do
    lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
    (cd "$T" && bash "$REPO/scripts/skill-feedback-log.sh" --skill codegraph --command c --outcome success)
  done
  run ranking
  [ "$status" -eq 0 ]
  [[ "$output" == *"Total invocations: 3"* ]]
  [[ "$output" == *"healthy"* ]]
}

@test "los textos dicen quién anota los usos y no niegan el anotador" {
  run grep -c 'ningún hook anota' "$REPO/docs/specs/SE-409-experience-to-skill-loop.spec.md"
  [ "$output" = "0" ]
  for f in docs/specs/SE-409-experience-to-skill-loop.spec.md \
    docs/rules/domain/skill-lifecycle.md .claude/commands/skill-rank.md; do
    grep -q 'live-progress-hook.sh' "$REPO/$f"
  done
  grep -q 'test-se409-s2-skill-telemetry.bats' "$REPO/docs/specs/SE-409-experience-to-skill-loop.spec.md"
  grep -q '/hub-audit' "$REPO/docs/specs/SE-409-experience-to-skill-loop.spec.md"
}

@test "si el registro falla, el hook no molesta: sale con 0 y sin salida" {
  printf 'raise SystemExit(3)\n' > "$T/scripts/skill-usage-tracker.py"
  run lanzar '{"tool_name":"Skill","session_id":"s-1","tool_input":{"skill":"codegraph"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
