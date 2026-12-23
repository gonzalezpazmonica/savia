#!/usr/bin/env bats

setup() {
  REPO="$BATS_TEST_DIRNAME/../.."
  REPO="$(cd "$REPO" && pwd)"
  TMP="$(mktemp -d "$BATS_TEST_TMPDIR/spec-lifecycle-codex.XXXXXX")"
  mkdir -p "$TMP/propuestas"
  export PROPUESTAS_DIR_OVERRIDE="$TMP/propuestas"
  export LOG_FILE_OVERRIDE="$TMP/LOG.md"
  export LOG_DIR_OVERRIDE="$TMP/LOG.d"
  SCRIPT="$REPO/scripts/spec-lifecycle.sh"
}

teardown() {
  rm -rf "$TMP"
}

make_spec() {
  local name="$1" status="$2"
  cat > "$TMP/propuestas/$name" <<EOF
---
spec_id: SPEC-CODEX-901
title: Fixture de ciclo
status: $status
---

Contenido que debe permanecer intacto.
EOF
}

@test "APPROVED rechaza identidad inventada y no altera spec" {
  make_spec approval.md PROPOSED
  cp "$TMP/propuestas/approval.md" "$TMP/before"
  run bash "$SCRIPT" --spec "$TMP/propuestas/approval.md" --status APPROVED --approved-by "Persona Revisora"
  [ "$status" -ne 0 ]
  cmp -s "$TMP/before" "$TMP/propuestas/approval.md"
}

@test "APPROVED sin firma rechaza nombres de agente adversariales y conserva spec" {
  for identity in "codex" "Claude Code" "Ａｇｅｎｔ" ""; do
    make_spec approval.md PROPOSED
    cp "$TMP/propuestas/approval.md" "$TMP/before"
    run bash "$SCRIPT" --spec "$TMP/propuestas/approval.md" --status APPROVED --approved-by "$identity"
    [ "$status" -ne 0 ]
    cmp -s "$TMP/before" "$TMP/propuestas/approval.md"
  done
}

@test "variables de entorno no acreditan aprobación" {
  make_spec approval.md PROPOSED
  cp "$TMP/propuestas/approval.md" "$TMP/before"
  SAVIA_APPROVED_BY="Persona Revisora" APPROVED_BY="Persona Revisora" APPROVAL_SIG="firma-falsa" \
    run bash "$SCRIPT" --spec "$TMP/propuestas/approval.md" --status APPROVED
  [ "$status" -ne 0 ]
  cmp -s "$TMP/before" "$TMP/propuestas/approval.md"
}

@test "transiciones no permitidas rechazan sin escribir" {
  make_spec invalid-transition.md PROPOSED
  cp "$TMP/propuestas/invalid-transition.md" "$TMP/before"
  run bash "$SCRIPT" --spec "$TMP/propuestas/invalid-transition.md" --status IMPLEMENTED
  [ "$status" -ne 0 ]
  cmp -s "$TMP/before" "$TMP/propuestas/invalid-transition.md"
}

@test "ruta con .. que escapa de propuestas se rechaza sin escribir" {
  make_spec placeholder.md PROPOSED
  cp "$TMP/propuestas/placeholder.md" "$TMP/outside.md"
  cp "$TMP/outside.md" "$TMP/before"
  run bash "$SCRIPT" --spec "$TMP/propuestas/../outside.md" --status REJECTED
  [ "$status" -ne 0 ]
  cmp -s "$TMP/before" "$TMP/outside.md"
}

@test "ruta absoluta fuera del repo se rechaza sin escribir" {
  run bash "$SCRIPT" --spec /etc/hostname --status REJECTED
  [ "$status" -ne 0 ]
  [ "$(cat /etc/hostname)" != "" ]
}

@test "symlink de spec hacia fuera se rechaza sin alterar destino" {
  make_spec placeholder.md PROPOSED
  cp "$TMP/propuestas/placeholder.md" "$TMP/outside-target.md"
  cp "$TMP/outside-target.md" "$TMP/before"
  ln -s "$TMP/outside-target.md" "$TMP/propuestas/link.md"
  run bash "$SCRIPT" --spec "$TMP/propuestas/link.md" --status REJECTED
  [ "$status" -ne 0 ]
  cmp -s "$TMP/before" "$TMP/outside-target.md"
}

@test "transición permitida cambia solo status y emite salida exacta" {
  make_spec valid.md PROPOSED
  cat > "$TMP/expected" <<EOF
---
spec_id: SPEC-CODEX-901
title: Fixture de ciclo
status: REJECTED
---

Contenido que debe permanecer intacto.
EOF
  run bash "$SCRIPT" --spec "$TMP/propuestas/valid.md" --status REJECTED
  [ "$status" -eq 0 ]
  [ "$output" = "Updated: $TMP/propuestas/valid.md (PROPOSED → REJECTED)
WARN: 'SPEC-CODEX-901' es un id heredado fuera del registro SE-NNN: sin entrada de LOG (SE-500)" ]
  cmp -s "$TMP/expected" "$TMP/propuestas/valid.md"
}
