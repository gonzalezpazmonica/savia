#!/usr/bin/env bats
# SE-409 S2: live-progress-hook anota el uso de skills para la retirada por desuso.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$T/.claude/hooks" "$T/scripts" "$T/home/.savia"
  cp -r "$REPO/.claude/hooks/lib" "$T/.claude/hooks/lib"
  cp "$REPO/.claude/hooks/live-progress-hook.sh" "$T/.claude/hooks/"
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

@test "llamadas simultáneas no pierden entradas" {
  for i in 1 2 3 4 5 6; do
    lanzar "{\"tool_name\":\"Skill\",\"session_id\":\"s-$i\",\"tool_input\":{\"skill\":\"caveman\"}}" &
  done
  wait
  [ "$(jq -r .session_id "$REG" | sort -u | wc -l)" -eq 6 ]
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
