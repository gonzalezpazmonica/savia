#!/usr/bin/env bats
# Skill diagram-design — criterio editorial de diagramas absorbido de
# cathrynlavery/diagram-design (MIT, commit c2ca51da4add9bb0ab0e4f3acecb96567cfb93b2).
# Prosa propia, sin texto ni guiones copiados. El test fija el contrato:
# frontmatter de Savia, tamaños, referencias resueltas, herramientas externas
# declaradas como opcionales y enlace desde diagram-generation.

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SKILL_DIR="$ROOT_DIR/.claude/skills/diagram-design"
  SKILL="$SKILL_DIR/SKILL.md"
  DOMAIN="$SKILL_DIR/DOMAIN.md"
}

@test "SKILL.md existe con name y description de disparo" {
  [ -f "$SKILL" ]
  head -1 "$SKILL" | grep -q '^---$'
  grep -q '^name: diagram-design$' "$SKILL"
  grep -Eq '^description: .*\b(Usar cuando|usar cuando)\b' "$SKILL"
}

@test "frontmatter declara madurez experimental y origen MIT" {
  grep -q 'savia.maturity: experimental' "$SKILL"
  grep -q 'savia.origin: "cathrynlavery/diagram-design (MIT' "$SKILL"
}

@test "DOMAIN.md existe, cita la licencia MIT y el commit de origen" {
  [ -f "$DOMAIN" ]
  grep -q 'MIT' "$DOMAIN"
  grep -q 'c2ca51da4add9bb0ab0e4f3acecb96567cfb93b2' "$DOMAIN"
}

@test "SKILL.md <= 100 líneas y DOMAIN.md <= 60" {
  [ "$(wc -l < "$SKILL")" -le 100 ]
  [ "$(wc -l < "$DOMAIN")" -le 60 ]
}

@test "cada referencia de la skill <= 150 líneas" {
  local f n=0
  for f in "$SKILL_DIR"/references/*.md; do
    [ -f "$f" ] || continue
    n=$((n+1))
    [ "$(wc -l < "$f")" -le 150 ]
  done
  [ "$n" -ge 3 ]
}

@test "toda ruta references/*.md citada en SKILL.md existe" {
  local refs r
  refs=$(grep -oE 'references/[a-z0-9-]+\.md' "$SKILL" | sort -u)
  [ -n "$refs" ]
  for r in $refs; do
    [ -f "$SKILL_DIR/$r" ]
  done
}

@test "las herramientas externas son opcionales, nunca instaladas" {
  grep -q '## Herramientas opcionales' "$SKILL"
  ! grep -Eqi '(pip|npm|apt(-get)?|brew) install' "$SKILL" "$SKILL_DIR"/references/*.md
}

@test "no trae guiones ni ejecutables del repo de origen" {
  [ -d "$SKILL_DIR" ]
  [ -z "$(find "$SKILL_DIR" -type f ! -name '*.md')" ]
}

@test "presupuesto de complejidad y reglas de conectores presentes" {
  grep -q 'Presupuesto de complejidad' "$SKILL"
  grep -q 'ortogonal' "$SKILL_DIR/references/connector-rules.md"
  grep -q 'role="img"' "$SKILL_DIR/references/connector-rules.md"
}

@test "diagram-generation enlaza la puerta de diseño" {
  grep -q 'diagram-design' "$ROOT_DIR/.claude/skills/diagram-generation/SKILL.md"
}

@test "el auditor de catálogo no da FAIL para la skill" {
  run bash "$ROOT_DIR/scripts/skill-catalog-auditor.sh" --skill diagram-design
  [ "$status" -eq 0 ]
}
