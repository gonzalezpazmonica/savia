#!/usr/bin/env bats
# tests/test-aud2-docs-r1.bats — la documentación y el CHANGELOG reflejan el comportamiento
# fail-closed de la ronda de cierre (revisión r1): SLM sin etiqueta excluido, firma HMAC de
# tarjetas corporativas y comprobación de enlaces simbólicos sin tragarse errores.

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FRAG="$REPO/CHANGELOG.d/20261212-fix-aud2-slm-pipeline-r1.md"
}

@test "el fragmento r1 ya no afirma que lo no marcado pasa" {
  run grep -c "lo no marcado pasa" "$FRAG"
  [ "$output" = "0" ]
  run grep -c "pendiente de la operadora" "$FRAG"
  [ "$output" = "0" ]
}

@test "hay fragmento de CHANGELOG para SLM sin etiqueta con --allow-unlabelled" {
  run grep -l -- "--allow-unlabelled" "$REPO"/CHANGELOG.d/*.md
  [ "$status" -eq 0 ]
}

@test "hay fragmento de CHANGELOG para la firma HMAC de tarjetas corporativas" {
  run grep -l "CORPORATE_TRUST_KEY_FILE" "$REPO"/CHANGELOG.d/*.md
  [ "$status" -eq 0 ]
}

@test "hay fragmento de CHANGELOG para tree_has_no_links fail-closed" {
  run grep -l "tree_has_no_links" "$REPO"/CHANGELOG.d/*.md
  [ "$status" -eq 0 ]
}

@test "corporate-model documenta aprovisionar la clave y firmar, y que HMAC es simetrico" {
  run grep -c "corporate-trust.key" "$REPO/docs/corporate-model.md"
  [ "$output" -ge 1 ]
  run grep -ci "simétric\|simetric" "$REPO/docs/corporate-model.md"
  [ "$output" -ge 1 ]
  run grep -c "corporate_sign_card" "$REPO/docs/corporate-model.md"
  [ "$output" -ge 1 ]
}

@test "slm-training-pipeline documenta --allow-unlabelled y la exclusion de lo no etiquetado" {
  run grep -c -- "--allow-unlabelled" "$REPO/docs/rules/domain/slm-training-pipeline.md"
  [ "$output" -ge 1 ]
}
