#!/usr/bin/env bats
# BATS tests for SE-473 S0 — medicion de almacenes de lecciones (solo lectura)
# Ref: docs/specs/SE-473-contestable-lessons.spec.md (AC1, AC2 primer requisito, D3)
# SCRIPT: scripts/lesson-pipeline.sh measure -> scripts/lib/lesson_measure.py
# Safety: cada test usa una raiz temporal propia; el script no escribe en ella.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="scripts/lesson-pipeline.sh"
  SCRIPT="$REPO_ROOT/$SCRIPT"
  unset SCL_VAULT_DIR LESSONS_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  WS="$(mktemp -d)"
  VAULT="$WS/vaults/SaviaLearning/learning"
  mkdir -p "$VAULT" "$WS/docs/learning-proposals" "$WS/.claude/instincts" "$WS/output/lessons"
  echo '{"entries":[]}' > "$WS/.claude/instincts/registry.json"
  printf '# CRITERIO\n' > "$WS/CRITERIO.md"
}

teardown() {
  rm -rf "$WS"
}

# lp <dir> <id> <lifecycle> [lineas extra de frontmatter]
lp() {
  {
    printf -- '---\nentity:\n  id: %s\n  lifecycle: %s\n  provenance: human_authored\n' "$2" "$3"
    printf '  evidence_hash: aaa\n  created_utc: 2026-10-01T00:00:00Z\n'
    [[ -n "${4:-}" ]] && printf '%b\n' "$4"
    printf -- '---\n\n## Diagnóstico\n\ntexto\n'
  } > "$1/$2.md"
}

# q <expresion python sobre el JSON d>
q() {
  python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print(eval(sys.argv[2]))' "$output" "$1"
}

measure() { run bash "$SCRIPT" measure --root "$WS" "$@"; }

vault_git() {
  git -C "$VAULT" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    -c core.hooksPath=/dev/null "$@"
}

@test "AC1: porcentajes por almacen de activas sin scope, evidencia y fecha" {
  lp "$VAULT" LP-1 active
  lp "$VAULT" LP-2 active '  scope:\n    frontend: x\n  evidence_refs:\n    - caso-1'
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['almacenes']['savialearning']['activas']")" = "2" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "50.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_evidence_refs']")" = "50.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_fecha']")" = "0.0" ]
}

@test "AC1: misma entrada, misma salida byte a byte y sin rutas absolutas" {
  lp "$VAULT" LP-1 active
  measure --seed 7
  first="$output"
  measure --seed 7
  [ "$status" -eq 0 ]
  [ "$output" = "$first" ]
  [[ "$output" != *"$WS"* ]]
}

@test "negativo (skip): una leccion no activa no cuenta en los porcentajes" {
  lp "$VAULT" LP-1 proposed
  lp "$VAULT" LP-2 canary
  measure
  [ "$(q "d['almacenes']['savialearning']['total']")" = "2" ]
  [ "$(q "d['almacenes']['savialearning']['activas']")" = "0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "None" ]
}

@test "empty: scope vacio, lista vacia o bloque sin hijos cuentan como ausentes" {
  lp "$VAULT" LP-1 active '  scope: {}\n  evidence_refs: []'
  lp "$VAULT" LP-2 active '  scope:\n  evidence_refs:\n  target: criterio'
  measure
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "100.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_evidence_refs']")" = "100.0" ]
}

# vacio <valor frontmatter>: la leccion no debe contar con ambito ni con evidencia
vacio() {
  lp "$VAULT" LP-1 active "$1"
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "100.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_evidence_refs']")" = "100.0" ]
}

@test "empty: un comentario no es un valor" {
  vacio '  scope: # pendiente\n  evidence_refs: []  # ninguna'
}

@test "empty: solo comentarios en el bloque sangrado" {
  vacio '  scope:\n    # pendiente\n  evidence_refs:\n# nada todavia\n    - # caso'
}

@test "empty: null en cualquier grafia, comillas y listas con espacios o elementos vacios" {
  vacio "  scope: Null\n  evidence_refs: [ ]"
  vacio "  scope: \"NULL\"\n  evidence_refs:\n    - ''\n    - null"
  vacio "  scope: { frontend: ~ }\n  evidence_refs: ['', \"\"]"
  vacio "  scope:\n    frontend:\n    dominio: null\n  evidence_refs: |\n"
}

@test "invalid: scope dentro de otro campo, bloque literal o fuera de la entidad no cuenta" {
  vacio '  origen:\n    scope: x\n    evidence_refs: [x]'
  vacio '  nota: |\n    scope: x\n    evidence_refs: [x]'
  vacio 'relations:\n  scope: x\n  evidence_refs: [x]'
}

@test "invalid: un texto multilinea de un instinto no inyecta metadatos" {
  echo '{"entries":[{"id":"i1","nota":"a\nscope: x\nevidence_refs: [x]"}]}' \
    > "$WS/.claude/instincts/registry.json"
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['almacenes']['instintos']['pct_sin_scope']")" = "100.0" ]
  [ "$(q "d['almacenes']['instintos']['pct_sin_evidence_refs']")" = "100.0" ]
}

@test "boundary: valores reales con comillas, comentario o almohadilla si cuentan" {
  lp "$VAULT" LP-1 active '  scope: "proyecto # 1"  # nota\n  evidence_refs: ["#1"]'
  lp "$VAULT" LP-2 active "  scope: # dimensiones\n    frontend: x\n  evidence_refs:\n  - caso  # uno"
  measure
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "0.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_evidence_refs']")" = "0.0" ]
}

@test "lifecycle entrecomillado o con comentario sigue siendo activa" {
  lp "$VAULT" LP-1 '"active"'
  lp "$VAULT" LP-2 'active  # nota'
  lp "$VAULT" LP-3 "'active'"
  measure
  [ "$(q "d['almacenes']['savialearning']['activas']")" = "3" ]
}

@test "invalid: scope citado en el cuerpo no cuenta como metadato" {
  lp "$VAULT" LP-1 active
  printf '\nscope: todo\nevidence_refs: [x]\n' >> "$VAULT/LP-1.md"
  measure
  [ "$(q "d['almacenes']['savialearning']['pct_sin_scope']")" = "100.0" ]
  [ "$(q "d['almacenes']['savialearning']['pct_sin_evidence_refs']")" = "100.0" ]
}

@test "missing: almacen ausente se informa como ausente, nunca como cero por ciento" {
  rm -rf "$WS/output/lessons"
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['almacenes']['lesson_pipeline']['estado']")" = "ausente" ]
  [ "$(q "'pct_sin_scope' in d['almacenes']['lesson_pipeline']")" = "False" ]
}

@test "lesson-pipeline, instintos y CRITERIO se miden con su propia nocion de activa" {
  printf -- '---\ndate: 2026-10-01\n---\n\nx\n' > "$WS/output/lessons/a.md"
  echo '{"entries":[{"id":"i1","created":"2026-10-01"},{"id":"i2","enabled":false}]}' \
    > "$WS/.claude/instincts/registry.json"
  printf '# C\n\nCRIT-001 — a\n  provenance: human_authored\n\nCRIT-002 — b\n  provenance: INFERRED\n' \
    > "$WS/CRITERIO.md"
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['almacenes']['lesson_pipeline']['activas']")" = "1" ]
  [ "$(q "d['almacenes']['lesson_pipeline']['pct_sin_fecha']")" = "0.0" ]
  [ "$(q "d['almacenes']['instintos']['activas']")" = "1" ]
  [ "$(q "d['almacenes']['criterio']['activas']")" = "1" ]
  [ "$(q "d['almacenes']['criterio']['total']")" = "2" ]
  [ "$(q "d['almacenes']['criterio']['inferred']")" = "1" ]
  [ "$(q "d['almacenes']['lesson_pipeline']['inferred']")" = "0" ]
}

@test "error: fichero sin frontmatter o registro roto salen con 4, sin resultado favorable" {
  printf 'sin cabecera\n' > "$VAULT/LP-9.md"
  measure
  [ "$status" -eq 4 ]
  [ "$(q "d['almacenes']['savialearning']['ilegibles']")" = "1" ]
  rm "$VAULT/LP-9.md"
  echo 'no es json' > "$WS/.claude/instincts/registry.json"
  measure
  [ "$status" -eq 4 ]
  [ "$(q "d['almacenes']['instintos']['estado']")" = "ilegible" ]
}

@test "AC2: lecciones unicas entre almacenes, con ambito y evidencia a la vez" {
  lp "$VAULT" LP-1 active '  scope: proyecto-x\n  evidence_refs: [caso]'
  lp "$WS/docs/learning-proposals" LP-1 active
  lp "$VAULT" LP-2 active '  scope: proyecto-x'
  measure
  [ "$(q "d['activas_unicas']")" = "2" ]
  [ "$(q "d['pct_con_scope_y_evidencia']")" = "50.0" ]
}

@test "muestra: reproducible con la semilla e insuficiente se declara" {
  for i in 1 2 3; do lp "$VAULT" "LP-$i" active; done
  measure --seed 1 --sample 2
  [ "$(q "len(d['muestra'])")" = "2" ]
  [ "$(q "d['muestra_insuficiente']")" = "False" ]
  first="$output"
  measure --seed 1 --sample 2
  [ "$output" = "$first" ]
  measure --sample 10
  [ "$(q "len(d['muestra'])")" = "3" ]
  [ "$(q "d['muestra_insuficiente']")" = "True" ]
}

@test "D3: cuenta las activas cuya evidencia cambio en el historial" {
  git -C "$VAULT" init -q
  lp "$VAULT" LP-1 active
  lp "$VAULT" LP-2 active
  vault_git add -A
  vault_git commit -qm alta
  sed -i 's/evidence_hash: aaa/evidence_hash: bbb/' "$VAULT/LP-1.md"
  vault_git commit -qam evidencia
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['plasticidad']['activas_con_historial']")" = "2" ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "1" ]
  [ "$(q "d['plasticidad']['solo_texto_reescrito']")" = "0" ]
}

@test "D3 negativo: cambiar de estado no es evidencia; reescribir texto se cuenta aparte" {
  git -C "$VAULT" init -q
  lp "$VAULT" LP-1 canary
  lp "$VAULT" LP-2 active
  vault_git add -A
  vault_git commit -qm alta
  sed -i 's/lifecycle: canary/lifecycle: active/' "$VAULT/LP-1.md"
  sed -i 's/^texto$/otro texto/' "$VAULT/LP-2.md"
  vault_git commit -qam cambios
  measure
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "0" ]
  [ "$(q "d['plasticidad']['solo_texto_reescrito']")" = "1" ]
}

@test "D3: sin historial git el dato es desconocido, no cero" {
  lp "$VAULT" LP-1 active
  GIT_CEILING_DIRECTORIES="$WS" measure
  [ "$(q "d['plasticidad']['activas_sin_historial']")" = "1" ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "None" ]
}

@test "D3: un caso nuevo en la seccion Evidencia cuenta como evidencia actualizada" {
  git -C "$VAULT" init -q
  lp "$VAULT" LP-1 active
  lp "$VAULT" LP-2 active
  printf '\n## Evidencia\n\nruta/a.md:111\n' >> "$VAULT/LP-1.md"
  printf '\n## Evidencia\n\nruta/b.md:222\n' >> "$VAULT/LP-2.md"
  vault_git add -A
  vault_git commit -qm alta
  printf 'ruta/c.md:333\n' >> "$VAULT/LP-1.md"
  vault_git commit -qam caso
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "1" ]
  [ "$(q "d['plasticidad']['solo_texto_reescrito']")" = "0" ]
}

@test "D3: la salida declara que la evidencia llegada como otra leccion no se mide" {
  lp "$VAULT" LP-1 active
  measure
  [ "$status" -eq 0 ]
  [ "$(q "'evidencia_registrada_como_otra_leccion' in d['plasticidad']['no_medido']")" = "True" ]
}

# historial <evidencia>: la leccion LP-1 con dos versiones de evidence_hash
historial() {
  git -C "$VAULT" init -q
  lp "$VAULT" LP-1 active
  vault_git add -A
  vault_git commit -qm alta
  sed -i 's/evidence_hash: aaa/evidence_hash: bbb/' "$VAULT/LP-1.md"
  vault_git commit -qam evidencia
}

desconocido() {
  [ "$status" -eq 0 ]
  [ "$(q "d['plasticidad']['activas_con_historial']")" = "0" ]
  [ "$(q "d['plasticidad']['activas_sin_historial']")" = "1" ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "None" ]
}

@test "D3: renombrar la nota no borra su cambio de evidencia" {
  historial
  vault_git mv LP-1.md LP-1-nombre-nuevo.md
  vault_git commit -qm renombre
  measure
  [ "$(q "d['plasticidad']['activas_con_historial']")" = "1" ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "1" ]
}

@test "D3: un clon superficial es historial desconocido, no cero cambios" {
  historial
  git clone -q --depth 1 "file://$VAULT" "$WS/clon"
  mkdir -p "$WS/otra"
  mv "$WS/clon" "$WS/otra/learning"
  measure --vault "$WS/otra"
  desconocido
}

@test "D3: una version ilegible es historial desconocido, no cero cambios" {
  historial
  blob="$(git -C "$VAULT" rev-parse HEAD~1:LP-1.md)"
  rm -f "$VAULT/.git/objects/${blob:0:2}/${blob:2}"
  measure
  desconocido
}

@test "D3: el historial de otra leccion seguido como renombre no cuenta como propio" {
  git -C "$VAULT" init -q
  lp "$VAULT" LP-1 active
  vault_git add -A
  vault_git commit -qm alta
  vault_git rm -q LP-1.md
  lp "$VAULT" LP-2 active
  sed -i 's/evidence_hash: aaa/evidence_hash: bbb/' "$VAULT/LP-2.md"
  vault_git add -A
  vault_git commit -qm sustitucion
  measure
  desconocido
}

@test "D3: una nota copiada de otra no hereda su historial" {
  historial
  cp "$VAULT/LP-1.md" "$VAULT/LP-2.md"
  sed -i 's/id: LP-1/id: LP-2/' "$VAULT/LP-2.md"
  vault_git add -A
  vault_git commit -qm copia
  measure
  [ "$(q "d['plasticidad']['activas_con_historial']")" = "2" ]
  [ "$(q "d['plasticidad']['evidencia_actualizada']")" = "1" ]
}

@test "spec: la evidencia de S0 declara lo que no se hizo y lo que D3 no mide" {
  spec="$REPO_ROOT/docs/specs/SE-473-contestable-lessons.spec.md"
  grep -q '^| AC2 |.*muestra manual de contraejemplos está incompleta' "$spec"
  grep -q '^| D3 |.*## Evidencia.*No mide la evidencia registrada como otra lección' "$spec"
}

@test "solo lectura: medir no modifica ningun fichero" {
  lp "$VAULT" LP-1 active
  before="$(find "$WS" -type f -exec sha256sum {} + | sort)"
  measure
  [ "$status" -eq 0 ]
  [ "$(find "$WS" -type f -exec sha256sum {} + | sort)" = "$before" ]
}

@test "invalid: argumento desconocido o raiz nonexistent salen con 2" {
  measure --nope
  [ "$status" -eq 2 ]
  run bash "$SCRIPT" measure --root "$WS/no-existe"
  [ "$status" -eq 2 ]
}

@test "el envoltorio mantiene set -uo pipefail" {
  head -3 "$SCRIPT" | grep -q "set -uo pipefail"
}

@test "zero: almacenes empty dan porcentajes null y muestra empty" {
  measure
  [ "$status" -eq 0 ]
  [ "$(q "d['activas_unicas']")" = "0" ]
  [ "$(q "d['pct_con_scope_y_evidencia']")" = "None" ]
  [ "$(q "d['muestra']")" = "[]" ]
}

@test "boundary: muestra zero es valida y negativa es un error de uso" {
  lp "$VAULT" LP-1 active
  measure --sample 0
  [ "$status" -eq 0 ]
  [ "$(q "d['muestra']")" = "[]" ]
  measure --sample -1
  [ "$status" -eq 2 ]
  [[ "$output" == *"--sample"* ]]
}
