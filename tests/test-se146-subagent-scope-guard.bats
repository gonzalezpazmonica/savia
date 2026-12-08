#!/usr/bin/env bats
# tests/test-se146-subagent-scope-guard.bats
# SE-146 — las 8 skills de mayor criticidad llevan el bloque
# `## Subagent Scope Guard` justo tras el frontmatter, con los estados de
# retorno canónicos, y siguen bajo 150 líneas.
# Ref: docs/specs/SE-146-subagent-stop-gate.spec.md (duplicado: SPEC-146)

SCRIPT="scripts/subagent-scope-guard-check.sh"

setup() {
  ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
  cd "$ROOT"
  TMPDIR_TEST="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

canonical() {
  printf -- '---\nname: x\ndescription: "Usar cuando x."\n---\n\n## Subagent Scope Guard\n\n> Reporta DONE/DONE_WITH_CONCERNS/BLOCKED.\n\n# Skill x\n' > "$1"
}

@test "SE-146: script declares set -euo pipefail" {
  grep -q "^set -euo pipefail" "$SCRIPT"
}

@test "SE-146: check_guard accepts the canonical layout" {
  canonical "$TMPDIR_TEST/SKILL.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -eq 0 ]
}

@test "SE-146: first_heading — rejects a skill whose first heading is not the guard" {
  printf -- '---\nname: x\n---\n\n# Skill x\n\n## Subagent Scope Guard\n\n> DONE/DONE_WITH_CONCERNS/BLOCKED\n' > "$TMPDIR_TEST/SKILL.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"primer heading"* ]]
}

@test "SE-146: guard_body — rejects a guard without DONE_WITH_CONCERNS" {
  printf -- '---\nname: x\n---\n\n## Subagent Scope Guard\n\n> Reporta DONE o BLOCKED.\n\n# Skill x\n' > "$TMPDIR_TEST/SKILL.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"DONE_WITH_CONCERNS"* ]]
}

@test "SE-146: rejects an empty file" {
  : > "$TMPDIR_TEST/SKILL.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
}

@test "SE-146: rejects a nonexistent skill file" {
  run bash "$SCRIPT" "$TMPDIR_TEST/no-such/SKILL.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"falta"* ]]
}

@test "SE-146: boundary — 150 lines passes, 151 lines fails" {
  canonical "$TMPDIR_TEST/SKILL.md"
  while [ "$(wc -l < "$TMPDIR_TEST/SKILL.md")" -lt 150 ]; do echo "x" >> "$TMPDIR_TEST/SKILL.md"; done
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -eq 0 ]
  echo "x" >> "$TMPDIR_TEST/SKILL.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
  [[ "$output" == *"150"* ]]
}

@test "SE-146: one bad file among good ones still fails the whole run" {
  canonical "$TMPDIR_TEST/ok.md"
  : > "$TMPDIR_TEST/bad.md"
  run bash "$SCRIPT" "$TMPDIR_TEST/ok.md" "$TMPDIR_TEST/bad.md"
  [ "$status" -eq 1 ]
}

@test "SE-146: the 8 critical skills carry the guard right after the frontmatter (no args)" {
  run bash "$SCRIPT"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-146: autonomous-safety documents the pattern" {
  grep -q "Subagent Scope Guard.*SE-146" docs/rules/domain/autonomous-safety.md
}
