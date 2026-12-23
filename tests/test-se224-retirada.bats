#!/usr/bin/env bats
# SE-224 — la spec retirada debe ser coherente consigo misma y con el generador del índice.
# Hallazgos de la revisión r1: P1-2 (Slice 1 «no registrada»), P1-3 (frontmatter),
# P2-4 (RETIRED no canónico), P2-5 (copia archivada sin nota), P2-6 (cifras sin hora).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SPEC="$REPO_ROOT/docs/propuestas/SE-224-headroom-effort-routing-verbosity.md"
  ARCHIVE="$REPO_ROOT/docs/specs-archive/2026/SE-224-headroom-effort-routing-verbosity.md"
  GEN="$REPO_ROOT/scripts/propuestas-index-gen.sh"
  TMPD="$(mktemp -d)"
}

teardown() {
  rm -rf "$TMPD"
}

@test "P1-3: frontmatter marca la Slice 2 como RETIRED" {
  run grep -E '^slice_2_status:[[:space:]]*RETIRED[[:space:]]*$' "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P1-3: el frontmatter ya no dice que la Slice 2 esta IMPLEMENTED" {
  run grep -E '^slice_2_status:[[:space:]]*IMPLEMENTED' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "P1-3: la nota del frontmatter menciona la retirada de la Slice 2" {
  run grep -E '^note:.*[Rr]etirad' "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P1-2: la spec no afirma que el sentinel no esta registrado" {
  run grep -E 'no registrada' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "P1-2: la spec dice que el sentinel esta registrado y se conserva" {
  run grep -E 'output-verbosity-sentinel\.sh`[^.]*, registrado en `\.claude/settings\.json`' "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P2-6: las cifras de telemetria llevan hora de medicion o total de lineas" {
  run grep -E 'medido el 2026-12-04 a las [0-9]{2}:[0-9]{2}' "$SPEC"
  [ "$status" -eq 0 ]
}

@test "P2-5: la copia archivada lleva nota de retirada" {
  run grep -E '^retired_at:|RETIRED' "$ARCHIVE"
  [ "$status" -eq 0 ]
}

@test "P2-4: el generador agrupa RETIRED en su propia seccion" {
  cat > "$TMPD/SE-RET.md" <<'EOF'
---
spec_id: SE-RET
title: Spec retirada
status: RETIRED
---
EOF
  PROPUESTAS_DIR_OVERRIDE="$TMPD" INDEX_FILE_OVERRIDE="$TMPD/INDEX.md" run bash "$GEN"
  [ "$status" -eq 0 ]
  run grep -E '^## RETIRED' "$TMPD/INDEX.md"
  [ "$status" -eq 0 ]
  run grep -E '^## UNLABELED' "$TMPD/INDEX.md"
  [ "$status" -ne 0 ]
}

@test "P2-4: SE-224 no esta en UNLABELED en el INDEX real" {
  run bash -c "awk '/^## /{sec=\$0} /SE-224/{print sec}' '$REPO_ROOT/docs/propuestas/INDEX.md'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"RETIRED"* ]]
}

# Rescate 2026-12-22: el cuerpo de la spec y el ROADMAP seguian dando la Slice 2 por viva.
@test "el encabezado de la Slice 2 la marca RETIRED, en la spec y en la copia archivada" {
  for f in "$SPEC" "$ARCHIVE"; do
    run grep -E '^### Slice 2 .*RETIRED' "$f"
    [ "$status" -eq 0 ]
    run grep -E '^### Slice 2 .*IMPLEMENTED' "$f"
    [ "$status" -ne 0 ]
  done
}

@test "toda linea del cuerpo que nombra el effort router como pieza dice que esta retirado" {
  for f in "$SPEC" "$ARCHIVE"; do
    run bash -c "grep -E '^(Implementaci.n:|\| Effort router|- Hook .output-effort-router)' '$f' | grep -vi 'retirad'"
    [ -z "$output" ]
  done
}

@test "el ROADMAP no presenta el effort router como pieza en uso" {
  run bash -c "grep -i 'effort router' '$REPO_ROOT/docs/propuestas/ROADMAP.md' | grep -vi 'retirad'"
  [ -z "$output" ]
}
