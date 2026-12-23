#!/usr/bin/env bats
# Endurecimiento de scripts/priority (auditoría Codex aud8): inyección en el
# validador, symlinks/--dir en backfill, «partial metadata» como error.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  BACKFILL_PY="$REPO_ROOT/scripts/priority/backfill-specs.py"
  VALIDATE_SH="$REPO_ROOT/scripts/priority/validate-spec-frontmatter.sh"
  T="$(mktemp -d)"
  MARK="$T/marker"
}

teardown() { rm -rf "$T"; }

mkspec() { # dir name value urgency effort score
  mkdir -p "$1"
  printf -- '---\nstatus: APPROVED\nvalue: %s\nurgency: %s\neffort_score: %s\npriority_score: %s\n---\nBody\n' \
    "$3" "$4" "$5" "$6" > "$1/$2.md"
}

@test "validate: valor con __import__ no se evalúa y falla" {
  mkspec "$T/specs" evil "__import__('pathlib').Path('$MARK').touch()" 50 10 5
  SPECS_DIR="$T/specs" run bash "$VALIDATE_SH"
  [ "$status" -ne 0 ]
  [ ! -e "$MARK" ]
}

@test "validate: urgency, effort_score y priority_score con código tampoco se evalúan" {
  local p="__import__('pathlib').Path('$MARK').touch()"
  local pos
  for pos in urgency effort score; do
    rm -rf "$T/specs"
    case $pos in
      urgency) mkspec "$T/specs" e 5 "$p" 10 5 ;;
      effort) mkspec "$T/specs" e 5 5 "$p" 5 ;;
      score) mkspec "$T/specs" e 5 5 10 "$p" ;;
    esac
    SPECS_DIR="$T/specs" run bash "$VALIDATE_SH"
    [ "$status" -ne 0 ]
    [ ! -e "$MARK" ]
  done
}

@test "validate: valores numéricos coherentes siguen pasando" {
  mkspec "$T/specs" ok 80 70 40 140
  SPECS_DIR="$T/specs" run bash "$VALIDATE_SH"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS=1  FAIL=0"* ]]
}

@test "validate: numérico incoherente sigue fallando con esperado" {
  mkspec "$T/specs" bad 80 70 40 999
  SPECS_DIR="$T/specs" run bash "$VALIDATE_SH"
  [ "$status" -eq 1 ]
  [[ "$output" == *"inconsistent"* && "$output" == *"140"* ]]
}

@test "backfill: symlink .md hacia fuera del repo no se escribe" {
  local root="$T/repo"; mkdir -p "$root/docs/propuestas" "$T/outside"
  printf -- '---\nstatus: APPROVED\n---\nBody\n' > "$T/outside/x.md"
  ln -s "$T/outside/x.md" "$root/docs/propuestas/x.md"
  local before; before="$(cat "$T/outside/x.md")"
  cd "$root"
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --dir docs/propuestas
  [ "$status" -ne 0 ]
  [ "$(cat "$T/outside/x.md")" = "$before" ]
}

@test "backfill: --dir fuera de la raíz del repo da salida distinta de 0" {
  local root="$T/repo"; mkdir -p "$root" "$T/elsewhere"
  printf -- '---\nstatus: APPROVED\n---\nBody\n' > "$T/elsewhere/y.md"
  cd "$root"
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --dir "$T/elsewhere"
  [ "$status" -ne 0 ]
  ! grep -q needs-triage "$T/elsewhere/y.md"
}

@test "backfill: --dir que escapa con .. o por symlink de directorio falla" {
  local root="$T/repo"; mkdir -p "$root/docs" "$T/elsewhere"
  ln -s "$T/elsewhere" "$root/docs/link"
  cd "$root"
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --dir docs/link
  [ "$status" -ne 0 ]
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --dir docs/../../elsewhere
  [ "$status" -ne 0 ]
}

@test "backfill: fichero regular dentro del repo sí se rellena" {
  local root="$T/repo"; mkdir -p "$root/docs/propuestas"
  printf -- '---\nstatus: APPROVED\n---\nBody\n' > "$root/docs/propuestas/z.md"
  cd "$root"
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --dir docs/propuestas
  [ "$status" -eq 0 ]
  grep -q 'needs-triage: true' "$root/docs/propuestas/z.md"
}

@test "backfill --validate: partial metadata cuenta como error" {
  local root="$T/repo"; mkdir -p "$root/docs/propuestas"
  printf -- '---\nstatus: APPROVED\nvalue: 50\nurgency: 40\neffort_score: 20\n---\nBody\n' > "$root/docs/propuestas/p.md"
  cd "$root"
  PRIORITY_REPO_ROOT="$root" run python3 "$BACKFILL_PY" --validate --dir docs/propuestas
  [ "$status" -ne 0 ]
  [[ "$output" != *"VALIDATION PASSED"* ]]
}
