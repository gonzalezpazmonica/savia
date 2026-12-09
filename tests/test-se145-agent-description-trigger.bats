#!/usr/bin/env bats
# tests/test-se145-agent-description-trigger.bats
# SE-145 (cierre, enmienda 2026-12-01): la description de cada agente dice
# CUÁNDO usarlo, con el mismo criterio que SE-209 aplica a las skills.
# Ref: docs/specs/SE-145-description-trap-fix.spec.md
# Ref: docs/rules/domain/skill-template-protocol.md (Description Protocol, SE-209)

SCRIPT="scripts/agent-description-trigger-check.py"
CHECKER="$SCRIPT"

setup() {
  ROOT="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." && pwd)"
  cd "$ROOT"
  TMPDIR_TEST="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPDIR_TEST"
}

make_agent() {
  local dir="$1" name="$2" desc_block="$3"
  mkdir -p "$dir"
  printf -- '---\nname: %s\n%s\nmodel: mid\n---\n\n# %s\n\nbody\n' \
    "$name" "$desc_block" "$name" > "$dir/$name.md"
}

@test "SE-145: checker exists and declares its purpose" {
  [ -f "$CHECKER" ]
  grep -q "SE-145" "$CHECKER"
}

@test "SE-145: agent with 'Usar cuando' passes" {
  make_agent "$TMPDIR_TEST/a" ok-agent 'description: "Revisa X. Usar cuando se cierra un sprint."'
  run python3 "$CHECKER" "$TMPDIR_TEST/a"
  [ "$status" -eq 0 ]
}

@test "SE-145: agent whose description only says what it does fails" {
  make_agent "$TMPDIR_TEST/b" bad-agent 'description: "Code Review Court judge — logic, tests, edge cases"'
  run python3 "$CHECKER" "$TMPDIR_TEST/b"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bad-agent"* ]]
}

@test "SE-145: folded block description (>) is parsed, not just the first line" {
  make_agent "$TMPDIR_TEST/c" folded-agent $'description: >\n  Analiza cosas con mucho detalle.\n  Usar PROACTIVELY cuando hay dudas.'
  run python3 "$CHECKER" "$TMPDIR_TEST/c"
  [ "$status" -eq 0 ]
}

@test "SE-145: 'User' inside a word is not a trigger (whole words only)" {
  make_agent "$TMPDIR_TEST/d" user-agent 'description: "Gestiona perfiles de User y housekeeping."'
  run python3 "$CHECKER" "$TMPDIR_TEST/d"
  [ "$status" -eq 1 ]
}

@test "SE-145: agent without description fails" {
  mkdir -p "$TMPDIR_TEST/e"
  printf -- '---\nname: nodesc\n---\n\n# nodesc\n' > "$TMPDIR_TEST/e/nodesc.md"
  run python3 "$CHECKER" "$TMPDIR_TEST/e"
  [ "$status" -eq 1 ]
  [[ "$output" == *"nodesc"* ]]
}

@test "SE-145: nonexistent directory is an error, not a silent pass" {
  run python3 "$CHECKER" "$TMPDIR_TEST/no-such-dir"
  [ "$status" -eq 2 ]
}

@test "SE-145: empty quoted description fails (description() returns empty)" {
  make_agent "$TMPDIR_TEST/f" empty-agent 'description: ""'
  run python3 "$CHECKER" "$TMPDIR_TEST/f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"empty-agent"* ]]
}

@test "SE-145: zero arguments is a usage error (main)" {
  run python3 "$CHECKER"
  [ "$status" -eq 2 ]
}

@test "SE-145: --parity with a single directory is a usage error" {
  run python3 "$CHECKER" --parity .claude/agents
  [ "$status" -eq 2 ]
}

@test "SE-145: check_parity flags a divergent description between frontends" {
  make_agent "$TMPDIR_TEST/x" twin 'description: "Hace X. Usar cuando A."'
  make_agent "$TMPDIR_TEST/y" twin 'description: "Hace X. Usar cuando B."'
  run python3 "$CHECKER" --parity "$TMPDIR_TEST/x" "$TMPDIR_TEST/y"
  [ "$status" -eq 1 ]
  [[ "$output" == *"twin.md"* ]]
}

@test "SE-145: agents() ignores subdirectories (only top-level agents count)" {
  make_agent "$TMPDIR_TEST/g" top 'description: "Hace X. Usar cuando A."'
  make_agent "$TMPDIR_TEST/g/sub" nested 'description: "sin disparo"'
  run python3 "$CHECKER" "$TMPDIR_TEST/g"
  [ "$status" -eq 0 ]
}

@test "SE-145: every .claude/agents description has a trigger (integration)" {
  run python3 "$CHECKER" .claude/agents
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: every .opencode/agents description has a trigger (integration)" {
  run python3 "$CHECKER" .opencode/agents
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: agents present in both frontends share the same description" {
  run python3 "$CHECKER" --parity .claude/agents .opencode/agents
  echo "$output"
  [ "$status" -eq 0 ]
}

# --- Revisión r1 (P1-1, P2-2): la spec no se cierra con la decisión abierta ---

SPEC="docs/specs/SE-145-description-trap-fix.spec.md"

@test "SE-145 spec: not IMPLEMENTED while its DECISION on trigger-only is pending" {
  if grep -q "DECISION pendiente" "$SPEC"; then
    run grep -E "^status: IMPLEMENTED" "$SPEC"
    [ "$status" -ne 0 ]
  fi
}

@test "SE-145 spec: the amendment does not claim the operator approved replacing AC-3" {
  run grep -E "^## Enmienda.*aprobada por la operadora" "$SPEC"
  [ "$status" -ne 0 ]
}

@test "SE-145 spec: names every skill that skill-validator still warns about (handover from SE-147)" {
  run bash tests/skill-behavior/skill-validator.sh
  warned="$(printf '%s\n' "$output" | awk '/^── .* ──$/ {name=$2} /WARN  description may be process-summary/ {print name}' | sort -u)"
  [ -n "$warned" ]
  # Solo cuenta la enmienda: la lista original de 98 skills ya nombra algunas.
  amendment="$(awk '/^## Enmienda/ {on=1} /^## References/ {on=0} on' "$SPEC")"
  [ -n "$amendment" ]
  for skill in $warned; do
    grep -q -- "$skill" <<<"$amendment" || { echo "falta $skill en la enmienda de $SPEC"; return 1; }
  done
}

# --- Revisión r1 (P2-3): escalares planos o entre comillas de varias líneas ---

@test "SE-145: multi-line plain scalar is read whole (trigger on the 2nd line passes)" {
  make_agent "$TMPDIR_TEST/h" plain-agent $'description: Analiza cosas con mucho detalle\n  y Usar cuando hay dudas.'
  run python3 "$CHECKER" "$TMPDIR_TEST/h"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: multi-line double-quoted scalar is read whole (trigger on the 2nd line passes)" {
  make_agent "$TMPDIR_TEST/i" dq-agent $'description: "Analiza cosas con mucho detalle.\n  Use when there are doubts."'
  run python3 "$CHECKER" "$TMPDIR_TEST/i"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145: multi-line plain scalar without trigger still fails" {
  make_agent "$TMPDIR_TEST/j" plain-bad $'description: Analiza cosas con mucho detalle\n  y genera informes.'
  run python3 "$CHECKER" "$TMPDIR_TEST/j"
  [ "$status" -eq 1 ]
  [[ "$output" == *"plain-bad"* ]]
}

@test "SE-145: parity compares the whole multi-line scalar, not just its first line" {
  make_agent "$TMPDIR_TEST/k" twin2 $'description: "Hace X.\n  Usar cuando A."'
  make_agent "$TMPDIR_TEST/l" twin2 $'description: "Hace X.\n  Usar cuando B."'
  run python3 "$CHECKER" --parity "$TMPDIR_TEST/k" "$TMPDIR_TEST/l"
  [ "$status" -eq 1 ]
}

# --- Revisión r1 (P2-1): la frase de disparo no mete verbos de proceso de AC-1 ---

@test "SE-145: no agent trigger clause says 'convenes' (AC-1 process word added by the trigger)" {
  run python3 - <<'PY'
import importlib.util, os, re
spec = importlib.util.spec_from_file_location("c", "scripts/agent-description-trigger-check.py")
c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
bad = []
for d in (".claude/agents", ".opencode/agents"):
    for f in c.agents(d):
        desc = c.description(os.path.join(d, f)) or ""
        m = c.TRIGGER.search(desc)
        if m and re.search(r"(?i)\bconvenes\b", desc[m.start():]):
            bad.append(f"{d}/{f}")
print("\n".join(bad))
raise SystemExit(1 if bad else 0)
PY
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "SE-145 spec: the amendment declares an admitted 'Motivo de la versión' (document-cycle)" {
  run bash scripts/document-cycle-check.sh
  echo "$output" | grep "SE-145" || true
  ! grep -q "SE-145-description-trap-fix.spec.md" <<<"$output"
}
