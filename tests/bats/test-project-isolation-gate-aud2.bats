#!/usr/bin/env bats
# tests/bats/test-project-isolation-gate-aud2.bats
# Auditoría externa 2026-12-11 (aislamiento entre proyectos): el gate debe
# comparar rutas RESUELTAS (../, symlinks) y fallar cerrado ante entrada ilegible.
# Todo en un directorio temporal; sin red ni ~/.savia.

HOOK="$BATS_TEST_DIRNAME/../../.claude/hooks/project-isolation-gate.sh"

setup() {
  WORKSPACE="$BATS_TEST_TMPDIR/workspace"
  mkdir -p "$WORKSPACE/projects/proj-a" "$WORKSPACE/projects/proj-b" "$WORKSPACE/.savia" "$WORKSPACE/output"
  echo "proj-a" > "$WORKSPACE/.savia/active-project"
  export SAVIA_WORKSPACE_DIR="$WORKSPACE"
  unset SAVIA_ACTIVE_PROJECT SAVIA_ALLOW_CROSS_PROJECT
}

teardown() {
  unset SAVIA_WORKSPACE_DIR SAVIA_ACTIVE_PROJECT SAVIA_ALLOW_CROSS_PROJECT
}

@test "AUD: ../ que sale del proyecto activo hacia otro proyecto → BLOQUEA" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/../proj-b/private.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"proj-b"* ]]
}

@test "AUD: symlink dentro del proyecto activo hacia otro proyecto → BLOQUEA" {
  echo secreto > "$WORKSPACE/projects/proj-b/private.txt"
  ln -s ../proj-b/private.txt "$WORKSPACE/projects/proj-a/enlace.txt"
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/enlace.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "AUD: symlink a un directorio de otro proyecto y fichero nuevo debajo → BLOQUEA" {
  ln -s ../proj-b "$WORKSPACE/projects/proj-a/dir-b"
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/dir-b/nuevo.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "AUD: ruta absoluta a otro proyecto con ../ → BLOQUEA" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"$WORKSPACE/projects/proj-a/../proj-b/x.md\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "AUD: JSON roto sin ruta literal reconocible con proyecto activo → BLOQUEA (fail-closed)" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":' | bash '$HOOK'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Fail-closed"* ]]
}

@test "AUD: JSON valido sin ruta evaluable sigue permitido" {
  run bash -c "echo '{\"tool_input\":{}}' | bash '$HOOK'"
  [ "$status" -eq 0 ]
}

@test "AUD: ../ que se queda dentro del proyecto activo → permite" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/sub/../x.md\"}}' | bash '$HOOK'"
  [ "$status" -eq 0 ]
}

@test "AUD: symlink que apunta a otro sitio del proyecto activo → permite" {
  mkdir -p "$WORKSPACE/projects/proj-a/real"
  ln -s real "$WORKSPACE/projects/proj-a/alias"
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/alias/x.md\"}}' | bash '$HOOK'"
  [ "$status" -eq 0 ]
}

@test "AUD: override explicito permite la ruta con ../ y deja rastro" {
  export SAVIA_ALLOW_CROSS_PROJECT=1
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/../proj-b/x.md\"}}' | bash '$HOOK'"
  [ "$status" -eq 0 ]
  grep -q '"cross_ref":"proj-b"' "$WORKSPACE/output/cross-project-audit.jsonl"
}

# ── Revisión r1: proyecto ajeno que es symlink hacia fuera del workspace ─────

@test "AUD-R1: ../ hacia un proyecto ajeno que es symlink externo → BLOQUEA" {
  EXT="$BATS_TEST_TMPDIR/externo"
  mkdir -p "$EXT"
  ln -s "$EXT" "$WORKSPACE/projects/proj-c"
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-a/../proj-c/x.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"proj-c"* ]]
}

@test "AUD-R1: ruta literal a proyecto ajeno symlink externo sigue bloqueando" {
  EXT="$BATS_TEST_TMPDIR/externo"
  mkdir -p "$EXT"
  ln -s "$EXT" "$WORKSPACE/projects/proj-c"
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"projects/proj-c/x.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}
