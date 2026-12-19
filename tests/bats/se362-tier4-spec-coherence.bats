#!/usr/bin/env bats
# SE-362 enmienda 2026-12-01 — coherencia de la spec de tier 4 con contra-evaluación externa.
# Ref: docs/specs/SE-362-risk-tiering.spec.md
# Comprobador: tests/se362_spec_check.py. Caso positivo (la spec real pasa) y casos negativos
# (copias mutadas reproducen cada hallazgo de la revisión r1 y fallan).

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SPEC="$REPO_ROOT/docs/specs/SE-362-risk-tiering.spec.md"
CHECK="$REPO_ROOT/tests/se362_spec_check.py"

setup() {
  MS="$BATS_TEST_TMPDIR/spec.md"
  cp "$SPEC" "$MS"
}

# mutate <fichero> <regex> <nuevo>: sustitución por regex (\1 expande el grupo); falla si no casa.
mutate() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import re, sys
p, pat, new = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
t, n = re.subn(pat, lambda m: m.expand(new), s, count=1)
if not n:
    sys.exit("mutación sin efecto: " + pat[:60])
open(p, "w", encoding="utf-8").write(t)
PY
}

@test "real: coherente" {
  run python3 -I "$CHECK" "$SPEC" "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "uso: sin argumentos sale 2" {
  run python3 -I "$CHECK"
  [ "$status" -eq 2 ]
}

@test "fichero ausente sale 2" {
  run python3 -I "$CHECK" "$BATS_TEST_TMPDIR/no-existe.md" "$REPO_ROOT"
  [ "$status" -eq 2 ]
}

@test "sin sección de enmienda sale 1" {
  mutate "$MS" '## Enmienda 2026-12-01' '## Otra cosa'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
}

@test "P1-1: vuelve «en tiers 1-3, core: false» → falla" {
  mutate "$MS" '(Añade un\s+campo `core: true\|false` y `class: "4"\|"4-core"`)' '\1 (en tiers 1-3, `core: false` y `class` = el tier)'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P1-1"* ]]
}

@test "P1-1: sin la regla is_core ⇒ tier 4 → falla" {
  mutate "$MS" '`is_core`([^.\n]*)⇒' '`is_core`\1->'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is_core ⇒ tier 4"* ]]
}

@test "P1-1: sin AC de opencode.json sola → falla" {
  mutate "$MS" '`opencode\.json` sol' '`opencode.json` junto a otra'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"opencode.json sola"* ]]
}

@test "P1: reintroducir la equivalencia del SHA externo → falla" {
  mutate "$MS" '(?i)cualquier cabeza nueva,\s*incluido un merge de `main`, exige un OK nuevo' 'una cabeza equivalente tras un merge de `main` conserva el OK externo'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P1:"* ]]
}

@test "P2-1: derived.sh fuera de la tabla del núcleo → falla" {
  mutate "$MS" '`scripts/derived\.sh`' '`scripts/otro.sh`'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-1: el ejecutor usa scripts/derived.sh"* ]]
}

@test "P2-1: derived-paths.txt fuera de la tabla del núcleo → falla" {
  mutate "$MS" '`scripts/derived-paths\.txt`' '`scripts/otro.txt`'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-1: el ejecutor usa scripts/derived-paths.txt"* ]]
}

@test "P2-1: confidentiality-scan.sh fuera del núcleo → falla" {
  mutate "$MS" '(\| N14 \|[^\n]*)`scripts/confidentiality-scan\.sh`' '\1`scripts/confidentiality-check.sh`'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"scripts/confidentiality-scan.sh"* ]]
}

@test "N14-N17: scripts de los gates de merge son núcleo; una ruta vecina no lo es" {
  for path in scripts/confidentiality-scan.sh scripts/propuestas-index-gen.sh scripts/roadmap.sh scripts/generate-blocklist.sh scripts/confidentiality-allowlist.txt scripts/confidentiality-blocklist.txt; do
    run python3 "$REPO_ROOT/scripts/risk-tier.py" --diff "$path" --json
    [ "$status" -eq 0 ]
    [[ "$output" == *'"tier": 4'* && "$output" == *'"core": true'* ]]
  done
  run python3 "$REPO_ROOT/scripts/risk-tier.py" --diff scripts/confidentiality-scan.sh.md --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"core": false'* ]]
}

@test "P2-1: derived_canon.py sin motivo → falla" {
  python3 -I - "$MS" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(s.replace("derived_canon.py", "otro_canon.py"))
PY
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"derived_canon.py fuera del núcleo"* ]]
}

@test "P2-2: AGENTS.md fuera de la tabla del núcleo → falla" {
  mutate "$MS" '(\| N6 \|[^\n]*)`AGENTS\.md`' '\1`OTRO.md`'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-2"* ]]
}

@test "P2-3: principios éticos fuera del núcleo → falla" {
  mutate "$MS" '(\| N\d+ \|[^\n]*)`docs/rules/domain/savia-ethical-principles\.md`' '\1`docs/rules/domain/otro.md`'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-3"*"no está en el núcleo"* ]]
}

@test "P2-3: principios éticos listados como no núcleo → falla" {
  mutate "$MS" '(\*\*Tier 4 \(no núcleo\)\.\*\*[^\n]*)' '\1 `docs/rules/domain/savia-ethical-principles.md`,'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-3: los principios éticos figuran como tier 4 no núcleo"* ]]
}

@test "P2-3: sin la pregunta pendiente a la operadora → falla" {
  mutate "$MS" '### E\.10 Decisiones pendientes de la operadora' '### E.10 Otra cosa'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Decisiones pendientes"* ]]
}

@test "P2-4: el deny local no se declara requisito de instalación → falla" {
  mutate "$MS" '(\| Credencial compartida[^\n]*?)requisito de instalación' '\1configuración'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-4"*"requisito de instalación"* ]]
}

@test "P2-4: residuo sin la instalación que no tiene el deny → falla" {
  mutate "$MS" '(\| Credencial compartida[^\n]*?)sin ese deny' '\1con ese deny'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"P2-4: el residuo"* ]]
}

# Revisión r1/r2 fix1787-ci3 (P2-1): la norma de tier 4 vive en reglas bajo demanda; el núcleo
# de arranque (savia-core.md, CLAUDE.md) queda intacto y acotado por la línea base de contexto fijo.
norma_tier4() {
  grep -q 'APPROVE correctness y security' "$1" && grep -q 'PR mixta' "$1" && grep -q 'otra instancia de Claude no cuenta' "$1"
}

@test "P2-1 r1: autonomous-safety.md (sección fuera de la región del núcleo) exige APPROVE correctness y security y PR mixta = núcleo" {
  norma_tier4 "$REPO_ROOT/docs/rules/domain/autonomous-safety.md"
  sec="$(sed -n '/^## Merge de tier 4 (SE-362)/,$p' "$REPO_ROOT/docs/rules/domain/autonomous-safety.md")"
  [[ "$sec" == *"APPROVE correctness y security"* ]]
}

@test "P2-1 r1: la norma de tier 4 no entra en el núcleo de arranque" {
  ! grep -q 'tier 4' "$REPO_ROOT/docs/rules/domain/savia-core.md"
  ! grep -qi 'Tier 4' "$REPO_ROOT/CLAUDE.md"
}

@test "negativo P2-1 r1: sin la frase de APPROVE o de PR mixta la comprobación falla" {
  f="$REPO_ROOT/docs/rules/domain/autonomous-safety.md"
  sed 's/APPROVE correctness y security/APPROVE/' "$f" > "$BATS_TEST_TMPDIR/a.md"
  run norma_tier4 "$BATS_TEST_TMPDIR/a.md"
  [ "$status" -ne 0 ]
  sed 's/PR mixta/PR/' "$f" > "$BATS_TEST_TMPDIR/b.md"
  run norma_tier4 "$BATS_TEST_TMPDIR/b.md"
  [ "$status" -ne 0 ]
}

# Revisión r1 fix1787-nucleo (P2-1): el fragmento no puede decir que no hay registro del rojo de CI;
# el fallo real fue el test 1 «real: coherente» de este fichero en 293d08861, arreglado por e8a19349d.
@test "P2-1 r1 nucleo: el CHANGELOG nombra el fallo real de BATS Hook Tests y no niega el registro" {
  f="$REPO_ROOT/CHANGELOG.d/se362-tier4-externa.md"
  run grep -q 'no tengo su registro' "$f"; [ "$status" -ne 0 ]
  grep -q 'real: coherente' "$f"
  grep -q '293d08861' "$f"
  grep -q 'e8a19349d' "$f"
}

# Revisión r1 fix1787-nucleo (P2-2): la sección de tier 4 declara su relación con la línea tier 3/4 del núcleo.
@test "P2-2 r1 nucleo: la sección de tier 4 declara la excepción a la línea tier 3/4 y su vía merge-sprint.sh" {
  sec="$(sed -n '/^## Merge de tier 4 (SE-362)/,$p' "$REPO_ROOT/docs/rules/domain/autonomous-safety.md")"
  [[ "$sec" == *"excepción a la línea tier 3/4"* ]]
  [[ "$sec" == *"merge-sprint.sh"* ]]
}
