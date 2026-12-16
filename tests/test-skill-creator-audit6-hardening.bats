#!/usr/bin/env bats
# Auditoría Codex skill-creator (2026-12-16): descripción hostil, catálogo vacío, enlaces en migración.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d)"
}
teardown() { rm -rf "$T"; }

@test "creator: descripción hostil no ejecuta nada ni añade claves al frontmatter" {
  mkdir -p "$T/s" "$T/t"
  desc=$'a $(touch '"$T"$'/PWNED) `touch '"$T"$'/PWNED2` b"\nevil: 1\nmetadata:\n  z: "q\\'
  SAVIA_SKILLS_DIR="$T/s" SAVIA_SKILL_TESTS_DIR="$T/t" run bash scripts/skill-creator.sh hostile-one --description "$desc"
  [ "$status" -eq 0 ]
  [ ! -e "$T/PWNED" ]
  [ ! -e "$T/PWNED2" ]
  f="$T/s/hostile-one/SKILL.md"
  [ "$(grep -c '^evil:' "$f")" -eq 0 ]
  [ "$(grep -c '^metadata:' "$f")" -eq 1 ]
  # El frontmatter se parsea como YAML y la descripción vuelve idéntica.
  printf '%s' "$desc" > "$T/desc.txt"
  run python3 -I -c '
import sys, yaml
text = open(sys.argv[1], encoding="utf-8").read()
fm = yaml.safe_load(text.split("---\n")[1])
assert set(fm) == {"name", "description", "metadata"}, set(fm)
assert fm["description"] == open(sys.argv[2], encoding="utf-8").read(), repr(fm["description"])
' "$f" "$T/desc.txt"
  [ "$status" -eq 0 ]
}

@test "auditor: catálogo vacío falla con mensaje" {
  mkdir "$T/e"
  SAVIA_SKILLS_DIR="$T/e" run bash scripts/skill-catalog-auditor.sh
  [ "$status" -ne 0 ]
  [[ "$output" == *"catálogo vacío"* ]]
}

@test "auditor: catálogo solo con _template falla" {
  mkdir -p "$T/e/_template"
  SAVIA_SKILLS_DIR="$T/e" run bash scripts/skill-catalog-auditor.sh
  [ "$status" -ne 0 ]
}

@test "audit --gate: catálogo vacío falla con mensaje" {
  mkdir "$T/e"
  SKILLS_DIR="$T/e" OUTPUT_DIR="$T/o" run bash scripts/skill-catalog-audit.sh --gate
  [ "$status" -ne 0 ]
  [[ "$output" == *"catálogo vacío"* ]]
}

@test "audit --report: catálogo vacío también falla" {
  mkdir "$T/e"
  SKILLS_DIR="$T/e" OUTPUT_DIR="$T/o" run bash scripts/skill-catalog-audit.sh
  [ "$status" -ne 0 ]
}

@test "migrate: no escribe a través de un SKILL.md enlace simbólico y lo dice" {
  mkdir -p "$T/m/a" "$T/out"
  printf -- '---\nname: a\ndescription: d\nlayer: core\n---\nbody\n' > "$T/out/real.md"
  cp "$T/out/real.md" "$T/orig.md"
  ln -s "$T/out/real.md" "$T/m/a/SKILL.md"
  SKILLS_DIR="$T/m" run python3 -I scripts/skill-frontmatter-migrate.py --apply
  [ "$status" -eq 0 ]
  cmp "$T/out/real.md" "$T/orig.md"
  [ -L "$T/m/a/SKILL.md" ]
  [[ "$output" == *"SKIPPED_UNSAFE"* ]]
  [[ "$output" == *"enlace simbólico"* ]]
}

@test "migrate: SKILL.md real dentro del catálogo sigue migrándose" {
  mkdir -p "$T/m/a"
  printf -- '---\nname: a\ndescription: d\nlayer: core\n---\nbody\n' > "$T/m/a/SKILL.md"
  SKILLS_DIR="$T/m" run python3 -I scripts/skill-frontmatter-migrate.py --apply
  [ "$status" -eq 0 ]
  [[ "$output" == *"Changed=1"* ]]
}
