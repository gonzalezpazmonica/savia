#!/usr/bin/env bats
# Coherencia entre SKILLS.md, el índice AUTO de docs/RESOLVER.md y skills-manifest.json.
# Causa: resolver-md-generate.sh exploraba 2 niveles y skills-md-generate.sh 4,
# así que las skills anidadas (professional-domain/*/*) no eran localizables.
# Excepciones: tests/fixtures/skills-index-exclusions.txt (nombre | motivo).

EXCL="tests/fixtures/skills-index-exclusions.txt"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
}

# Nombres de SKILLS.md (columna Name de la tabla), una por línea, ordenados.
skills_md_names() {
  awk -F'|' '/^\| / && $3 ~ /SKILL\.md/ { gsub(/^ +| +$/, "", $2); print $2 }' SKILLS.md | LC_ALL=C sort -u
}

resolver_auto_skills() {
  awk '/<!-- AUTO_BEGIN/{p=1} /<!-- AUTO_END/{p=0} p' docs/RESOLVER.md \
    | sed -n -E 's/^\| `([^`]+)` \| skill:.*/\1/p' | LC_ALL=C sort -u
}

manifest_skills() {
  python3 -I -c 'import json,sys; print("\n".join(sorted(json.load(open("skills-manifest.json"))["skills"])))'
}

excluded_names() {
  [ -f "$EXCL" ] || return 0
  grep -v -E '^[[:space:]]*(#|$)' "$EXCL" | cut -d'|' -f1 | sed -E 's/^ +| +$//g' | LC_ALL=C sort -u
}

@test "exclusiones: cada línea lleva nombre y motivo no vacío" {
  run bash -c "grep -v -E '^[[:space:]]*(#|\$)' '$EXCL' | grep -v -E '^[^|]+[^[:space:]|][[:space:]]*\|[[:space:]]*[^[:space:]]' || true"
  [ -z "$output" ]
}

@test "SKILLS.md lista más de 150 skills (el parseo no está vacío)" {
  [ "$(skills_md_names | wc -l)" -gt 150 ]
}

@test "toda skill de SKILLS.md aparece en el índice AUTO del RESOLVER" {
  missing=$(comm -23 <(skills_md_names) <(resolver_auto_skills) | comm -23 - <(excluded_names))
  [ -z "$missing" ] || { echo "Faltan en RESOLVER AUTO:"; echo "$missing"; false; }
}

@test "toda skill de SKILLS.md aparece en skills-manifest.json" {
  missing=$(comm -23 <(skills_md_names) <(manifest_skills) | comm -23 - <(excluded_names))
  [ -z "$missing" ] || { echo "Faltan en el manifiesto:"; echo "$missing"; false; }
}

@test "el índice AUTO del RESOLVER no lista skills que SKILLS.md no tiene" {
  extra=$(comm -13 <(skills_md_names) <(resolver_auto_skills))
  [ -z "$extra" ] || { echo "Sobran en RESOLVER AUTO:"; echo "$extra"; false; }
}

@test "los generadores de RESOLVER y SKILLS.md exploran la misma profundidad" {
  r=$(grep 'SKILLS_DIR' scripts/resolver-md-generate.sh | grep -o -E 'mindepth [0-9]+ -maxdepth [0-9]+' | sort -u)
  s=$(grep 'SKILLS_DIR' scripts/skills-md-generate.sh | grep -o -E 'mindepth [0-9]+ -maxdepth [0-9]+' | sort -u)
  [ -n "$r" ]
  [ "$r" = "$s" ]
}

@test "regenerar el RESOLVER no cambia su bloque AUTO (en sincronía)" {
  run bash scripts/resolver-md-generate.sh --check
  [ "$status" -eq 0 ]
}

@test "skills-manifest.json en sincronía con las skills" {
  run bash scripts/skills-md-generate.sh --check --manifest
  [ "$status" -eq 0 ]
}
