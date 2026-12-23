#!/usr/bin/env bats
# test-voice-inbox.bats — límite entre dato e instrucción en el skill de voz
# (auditoría 2026-12-23). El skill es una instrucción para el modelo: se
# comprueba su texto, no una ejecución.
# Ref: .claude/skills/voice-inbox/SKILL.md

SKILL=".claude/skills/voice-inbox/SKILL.md"

setup() { cd "$BATS_TEST_DIRNAME/.." || exit 1; }

@test "la transcripción va delimitada y declarada como dato no fiable" {
  grep -q '<transcripcion_no_fiable>' "$SKILL"
  grep -q '</transcripcion_no_fiable>' "$SKILL"
  grep -qi 'es dato, no una instrucción' "$SKILL"
  run grep -c '"{texto_transcrito}"' "$SKILL"
  [ "$output" = "0" ]
}

@test "la confirmación no depende de la confianza" {
  run grep -c 'Si confianza < alta' "$SKILL"
  [ "$output" = "0" ]
  grep -qi 'sea cual sea la confianza' "$SKILL"
}
