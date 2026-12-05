#!/usr/bin/env bats
# tests/test-standards-gate-file-size-repo.bats — el check `file-size` del Standards Compliance Gate
# debe pasar sobre el propio repo. La #1675 llevó docs/rules/domain/scl-001-learning-loop.md a 157
# líneas (tope 150) y main quedó en rojo: toda PR que se ponía al día heredaba el FAIL (#1695, #1699).
# El arreglo recorta la regla moviendo la referencia de uso a un fichero aparte, sin perder contenido
# y sin añadir excepciones al gate.

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  RULE="$REPO_ROOT/docs/rules/domain/scl-001-learning-loop.md"
  USO="$REPO_ROOT/docs/rules/domain/scl-001-learning-loop-uso.md"
}

@test "file-size: el gate da PASS sobre el repo" {
  run bash "$REPO_ROOT/scripts/standards-compliance-gate.sh" --check file-size
  [ "$status" -eq 0 ]
  [[ "$output" == *"file-size: PASS"* ]]
}

@test "file-size: scl-001-learning-loop.md no supera 150 lineas" {
  [ "$(wc -l < "$RULE")" -le 150 ]
}

@test "file-size: el arreglo no añade excepciones al gate" {
  run grep -c "scl-001-learning-loop" "$REPO_ROOT/scripts/standards-compliance-gate.sh"
  [ "$output" = "0" ]
}

@test "scl-001: la regla enlaza la referencia de uso y esta conserva las ordenes" {
  grep -q "scl-001-learning-loop-uso.md" "$RULE"
  [ -f "$USO" ]
  for s in learning-proposal.sh learning-lifecycle.sh learning-rollback.sh learning-metric.sh \
           learning-report.sh learning-guard.sh learning-divergence.sh learning-autonomy.sh \
           "--human-trailer <sha:40hex|se488:id>"; do
    grep -qF -- "$s" "$USO"
  done
}

@test "scl-001: el limite del gate de no auto-activacion sigue en la regla" {
  grep -q "valida el \*formato\*, no la \*autoría\*" "$RULE"
  grep -q "RESTO-497-b" "$RULE"
}
