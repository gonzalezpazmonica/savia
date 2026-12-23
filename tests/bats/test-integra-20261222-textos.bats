#!/usr/bin/env bats
# Ref: docs/specs/SE-537-sonora-conversacion-claude.spec.md
# Revisión r1 del tren integra-20261222 (P2-1 y P2-2): lo que publican los textos
# sobre scripts/lint-aritmetica-sin-uint.sh tiene que ser cierto, y la evidencia
# de SE-537 no lleva datos del equipo de trabajo de nadie.

SCRIPT="scripts/lint-aritmetica-sin-uint.sh"
NEUTRA='En algunos equipos solo vale la cuenta de Claude que fija la organización'

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TMP="$(mktemp -d)"
  EVIDENCIA="$ROOT/docs/evidence/se537/s0-medicion-stream-json.md"
  # Consolidado el fragmento, el mismo texto vive en CHANGELOG.md.
  TEXTO="$ROOT/CHANGELOG.d/c8-lint-aritmetica.md"
  [[ -f "$TEXTO" ]] || TEXTO="$ROOT/CHANGELOG.md"
}

teardown() {
  command rm -r "$TMP"
}

# Falla si el texto promete rc=0 y el lint no salió con 0, o si no hay texto.
promesa_cierta() {
  local fichero="$1" rc="$2"
  [[ -s "$fichero" ]] || return 2
  [[ "$rc" -eq 0 ]] && return 0
  ! grep -q 'El lint sale con rc=0' "$fichero"
}

# Falla si el texto describe el equipo de trabajo, o si no hay texto.
sin_datos_de_equipo() {
  [[ -s "$1" ]] || return 2
  ! grep -qiE 'Mac del trabajo|condiciones de la organización' "$1"
}

@test "el texto publicado del lint no promete rc=0 si el lint no sale con rc=0" {
  run bash "$ROOT/$SCRIPT"
  local rc="$status"
  # Un lint que revienta (rc=2) no sirve para juzgar la promesa.
  [ "$rc" -le 1 ]
  [[ "$output" == *"ANALIZADOS:"* ]]
  run promesa_cierta "$TEXTO" "$rc"
  [ "$status" -eq 0 ]
}

@test "el texto cuenta las 19 entradas retiradas, incluidas las de #1836 y las del límite de profundidad" {
  grep -q 'Retira 19 entradas' "$TEXTO"
  grep -q '#1836' "$TEXTO"
  grep -q '4 de agent-depth-limit' "$TEXTO"
}

@test "la evidencia de SE-537 usa la fórmula neutra sobre la cuenta" {
  run sin_datos_de_equipo "$EVIDENCIA"
  [ "$status" -eq 0 ]
  grep -q "$NEUTRA" "$EVIDENCIA"
}

@test "negativo: rechaza una promesa de rc=0 con el lint en error" {
  printf '%s\n' 'antes de la aritmética. El lint sale con rc=0.' > "$TMP/frag.md"
  run promesa_cierta "$TMP/frag.md" 1
  [ "$status" -eq 1 ]
  run promesa_cierta "$TMP/frag.md" 0
  [ "$status" -eq 0 ]
}

@test "negativo: rechaza la frase sobre el equipo de trabajo" {
  printf '%s\n' 'en el Mac del trabajo vale solo una cuenta' > "$TMP/doc.md"
  run sin_datos_de_equipo "$TMP/doc.md"
  [ "$status" -eq 1 ]
}

@test "borde: texto empty o nonexistent no cuenta como válido" {
  : > "$TMP/vacio.md"
  run promesa_cierta "$TMP/vacio.md" 1
  [ "$status" -eq 2 ]
  run sin_datos_de_equipo "$TMP/no-existe.md"
  [ "$status" -eq 2 ]
}

@test "borde: con rc zero el texto puede prometer el resultado" {
  printf '%s\n' 'El lint sale con rc=0.' > "$TMP/frag.md"
  run promesa_cierta "$TMP/frag.md" 0
  [ "$status" -eq 0 ]
}

@test "borde: la fórmula neutra no se confunde con datos de un equipo" {
  printf '%s\n' "$NEUTRA." > "$TMP/doc.md"
  run sin_datos_de_equipo "$TMP/doc.md"
  [ "$status" -eq 0 ]
}

@test "el lint comprobado usa set -uo pipefail y rechaza un root nonexistent" {
  grep -q 'set -uo pipefail' "$ROOT/$SCRIPT"
  run bash "$ROOT/$SCRIPT" --root "$TMP/no-existe"
  [ "$status" -eq 2 ]
}

# Revisión r1 de tdd-codex-hallazgos (P2-1 y P2-5).
fragmento_codex() {
  local f="$ROOT/CHANGELOG.d/20261223-tdd-codex-hallazgos.md"
  [[ -f "$f" ]] || f="$ROOT/CHANGELOG.md"
  printf '%s' "$f"
}

@test "el texto de las suites de Codex declara que el hook va en la rama y qué cambia" {
  local f
  f="$(fragmento_codex)"
  run grep -c 'va en un parche aparte' "$f"
  [ "$output" -eq 0 ]
  grep -q 'vault-frontmatter-gate.sh.*la ruta escrita y la resuelta' "$f"
  grep -q 'bloquea si no puede resolver' "$f"
}

@test "la carrera conocida del cerrojo de savia-runs queda anotada para seguimiento" {
  grep -q 'savia-runs.sh.*carrera' "$(fragmento_codex)"
}

@test "la evidencia de SE-537 no publica identificadores de sesión ni restos del trabajo" {
  [ -s "$EVIDENCIA" ]
  run grep -cE '[0-9a-f]{8}-…|[0-9a-f]{8}-[0-9a-f]{4}-' "$EVIDENCIA"
  [ "$output" -eq 0 ]
  run grep -c 'no puedo borrarlos' "$EVIDENCIA"
  [ "$output" -eq 0 ]
}
