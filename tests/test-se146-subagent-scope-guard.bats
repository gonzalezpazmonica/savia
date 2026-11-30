#!/usr/bin/env bats
# tests/test-se146-subagent-scope-guard.bats
# SE-146 — las 8 skills de mayor criticidad llevan el bloque
# `## Subagent Scope Guard` justo tras el frontmatter, con los estados de
# retorno canónicos, y siguen bajo 150 líneas.
# Ref: docs/specs/SE-146-subagent-stop-gate.spec.md

SKILLS_DIR=".claude/skills"
GUARDED=(spec-driven-development adversarial-security overnight-sprint
  code-improvement-loop tdd-vertical-slices dag-scheduling
  consensus-validation verification-lattice)

setup() {
  ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
  cd "$ROOT"
  TMPDIR_TEST="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

# Primer heading tras cerrar el frontmatter.
first_heading() {
  awk 'NR==1 && /^---$/ {fm=1; next} fm && /^---$/ {fm=0; next} !fm && /^#/ {print; exit}' "$1"
}

guard_body() {
  awk '/^## Subagent Scope Guard/{f=1;next} /^#/{f=0} f' "$1" | tr '\n' ' '
}

check_guard() {
  local f="$1"
  [ -f "$f" ] || { echo "falta $f"; return 1; }
  [ "$(first_heading "$f")" = "## Subagent Scope Guard" ] || { echo "guard no es el primer heading: $f"; return 1; }
  local body; body="$(guard_body "$f")"
  for state in DONE DONE_WITH_CONCERNS BLOCKED; do
    [[ "$body" == *"$state"* ]] || { echo "sin estado $state: $f"; return 1; }
  done
  [ "$(wc -l < "$f")" -le 150 ] || { echo ">150 líneas: $f"; return 1; }
}

@test "SE-146: checker rejects a skill whose first heading is not the guard" {
  printf -- '---\nname: x\ndescription: "Usar cuando x."\n---\n\n# Skill x\n\n## Subagent Scope Guard\n\n> DONE/DONE_WITH_CONCERNS/BLOCKED\n' > "$TMPDIR_TEST/SKILL.md"
  run check_guard "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
}

@test "SE-146: checker rejects a guard without DONE_WITH_CONCERNS" {
  printf -- '---\nname: x\ndescription: "Usar cuando x."\n---\n\n## Subagent Scope Guard\n\n> Reporta DONE o BLOCKED.\n\n# Skill x\n' > "$TMPDIR_TEST/SKILL.md"
  run check_guard "$TMPDIR_TEST/SKILL.md"
  [ "$status" -ne 0 ]
}

@test "SE-146: checker accepts the canonical layout" {
  printf -- '---\nname: x\ndescription: "Usar cuando x."\n---\n\n## Subagent Scope Guard\n\n> Reporta DONE/DONE_WITH_CONCERNS/BLOCKED.\n\n# Skill x\n' > "$TMPDIR_TEST/SKILL.md"
  run check_guard "$TMPDIR_TEST/SKILL.md"
  [ "$status" -eq 0 ]
}

@test "SE-146: the 8 critical skills carry the guard right after the frontmatter" {
  for s in "${GUARDED[@]}"; do
    run check_guard "$SKILLS_DIR/$s/SKILL.md"
    echo "$output"
    [ "$status" -eq 0 ]
  done
}

@test "SE-146: autonomous-safety documents the pattern" {
  grep -q "Subagent Scope Guard.*SE-146" docs/rules/domain/autonomous-safety.md
}
