#!/usr/bin/env bats
# SE-543 — coherencia de la spec de KEV, EPSS y vigía diaria en Pulse.
# Ref: docs/specs/SE-543-kev-epss-y-vigia-diaria-de-dependencias.spec.md
# Comprobador: tests/se543_spec_check.py. Caso positivo (la spec real pasa) y casos
# negativos (copias mutadas reproducen cada hallazgo de la revisión r1 y fallan).

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SPEC="$REPO_ROOT/docs/specs/SE-543-kev-epss-y-vigia-diaria-de-dependencias.spec.md"
CHECK="$REPO_ROOT/tests/se543_spec_check.py"

setup() {
  MS="$BATS_TEST_TMPDIR/spec.md"
  cp "$SPEC" "$MS"
}

# mutate <fichero> <regex> <nuevo>: sustitución por regex; falla si no casa.
mutate() {
  python3 -I - "$1" "$2" "$3" <<'PY'
import re, sys
p, pat, new = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
t, n = re.subn(pat, lambda m: new, s, count=1)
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
  run python3 -I "$CHECK" /nonexistent/spec.md "$REPO_ROOT"
  [ "$status" -eq 2 ]
}

@test "P1-1: pillow 12.3.0 atribuido a Sonora falla" {
  printf '\nsavia usa pillow 12.2.0 y 12.3.0 (Sonora).\n' >> "$MS"
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"12.3.0 sin atribuir"* ]]
}

@test "P2-1: ejemplo sin qué hacer falla" {
  mutate "$MS" 'Arreglo: subir a 6\.2\.4 o posterior\. ' ''
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no dice qué hacer"* ]]
}

@test "P2-1: campo de ejemplo de más de 300 caracteres falla" {
  mutate "$MS" '    Si aplazas: ' "    Si aplazas: $(printf 'x%.0s' $(seq 1 301)) "
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"> 300"* ]]
}

@test "P2-2: nombre con punto falla contra el patrón de id del esquema" {
  mutate "$MS" '\[A-Za-z0-9_-\]\{0,39\}' '[A-Za-z0-9_.-]{0,39}'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"que el id de peticiones.schema.json no admite"* ]]
}

@test "P2-2: id solo por (repo, aviso) falla" {
  mutate "$MS" 'id `dependencias-[^`]+`[^\n]*' 'id `dependencias-<repo>-<aviso>`.'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no distingue la clave completa"* ]]
}

@test "P2-3: sin la regla de conservar vigentes falla" {
  mutate "$MS" 'se conservan hasta su `caduca`' 'se reescriben en cada pasada'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"se conservan hasta su"* ]]
}

@test "P2-3: sin AC de tercera pasada falla" {
  mutate "$MS" 'tercera pasada' 'otra pasada'
  run python3 -I "$CHECK" "$MS" "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"tercera pasada"* ]]
}
