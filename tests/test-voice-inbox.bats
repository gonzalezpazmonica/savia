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

@test "ningún documento de voz permite ejecutar sin confirmación" {
  run grep -l 'VOICE_AUTO_EXECUTE' "$SKILL" .claude/commands/inbox-check.md docs/rules/domain/messaging-config.md
  [ "$status" -eq 1 ]
  grep -qi 'sea cual sea la confianza' .claude/commands/inbox-check.md
  grep -qi 'sea cual sea la confianza' docs/rules/domain/messaging-config.md
}

@test "el skill de voz no tiene espacios sobrantes al final de línea" {
  run grep -c ' $' "$SKILL"
  [ "$output" = "0" ]
}
