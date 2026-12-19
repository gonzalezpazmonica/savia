#!/usr/bin/env bats
# tests/test-ubiquitous-language-certified.bats — estado «certified» del glosario (A1)
# Formato de estado: el de los glosarios SKOS de SaviaDomains,
#   status: {state: draft|certified, person, date ISO}
# Nada sale certified por extracción automática; solo la orden --certify.
# Ref: scripts/extract-domain-entities.py, .claude/skills/ubiquitous-language/SKILL.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
SCRIPT="$ROOT/scripts/extract-domain-entities.py"
SKILL="$ROOT/.claude/skills/ubiquitous-language/SKILL.md"

setup() {
    TMP_DIR="$(mktemp -d)"
    INPUT_FILE="$TMP_DIR/input.md"
    cat > "$INPUT_FILE" <<'EOF'
# Test Domain Document

The Sprint is the core cadence. Each Sprint contains PBIs decomposed into Slices.
An Era groups several Sprints around a theme. Each PBI has Acceptance Criteria (AC).
The Sprint velocity is measured in story points. Slices map to vertical cuts of a PBI.
The Era ends with a retrospective. AC items are verified before closing a Sprint.
EOF
    CTX="$TMP_DIR/CONTEXT.md"
    OUT="$TMP_DIR/output"
}

teardown() {
    [[ -n "${TMP_DIR:-}" && -d "$TMP_DIR" ]] && rm -rf "$TMP_DIR"
}

write_ctx() {  # $1 = celda de estado de la fila Sprint, $2 = definición
    cat > "$CTX" <<EOF
# Domain Glossary — t

| Term | Definition | Status |
|------|------------|--------|
| Sprint | $2 | $1 |
EOF
}

add_source_table() {  # la fuente trae una definición explícita de Sprint
    printf '\n| Term | Definition |\n|------|------------|\n| Sprint | Cadencia fija de dos semanas |\n' >> "$INPUT_FILE"
}

run_ex() {
    run python3 "$SCRIPT" --project t --input "$INPUT_FILE" --context "$CTX" \
        --output-dir "$OUT" "$@"
}

# ── AC1: formato ──────────────────────────────────────────────────────────────

@test "AC1: --certify escribe state, person y date ISO" {
    write_ctx "stable" "The Sprint is the core cadence"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint --person Ana --date 2026-12-02
    [ "$status" -eq 0 ]
    grep -F '| Sprint | The Sprint is the core cadence | {state: certified, person: Ana, date: 2026-12-02} |' "$CTX"
}

@test "AC1: --certify sin --date usa la fecha de hoy en ISO" {
    write_ctx "[REVIEW]" "The Sprint is the core cadence"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint --person Ana
    [ "$status" -eq 0 ]
    grep -E "state: certified, person: Ana, date: [0-9]{4}-[0-9]{2}-[0-9]{2}\}" "$CTX"
}

@test "AC1 neg: --certify sin --person es rechazado y no escribe" {
    write_ctx "stable" "The Sprint is the core cadence"
    cp "$CTX" "$TMP_DIR/antes.md"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint
    [ "$status" -ne 0 ]
    cmp "$CTX" "$TMP_DIR/antes.md"
}

@test "AC1 neg: --certify con fecha inválida es rechazado y no escribe" {
    write_ctx "stable" "The Sprint is the core cadence"
    cp "$CTX" "$TMP_DIR/antes.md"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint --person Ana --date 2026-13-45
    [ "$status" -ne 0 ]
    cmp "$CTX" "$TMP_DIR/antes.md"
}

@test "AC1 neg: --certify de un término inexistente es rechazado" {
    write_ctx "stable" "The Sprint is the core cadence"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Nada --person Ana
    [ "$status" -ne 0 ]
}

@test "AC1 neg: --certify no se combina con --auto-update" {
    write_ctx "stable" "The Sprint is the core cadence"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint --person Ana --auto-update
    [ "$status" -ne 0 ]
}

@test "AC1 neg: certified sin persona en el fichero es rechazado" {
    write_ctx "{state: certified, date: 2026-12-02}" "The Sprint is the core cadence"
    run_ex
    [ "$status" -ne 0 ]
    [[ "$output" == *"certified"* ]]
}

@test "AC1 neg: certified con fecha inválida en el fichero es rechazado" {
    write_ctx "{state: certified, person: Ana, date: ayer}" "The Sprint is the core cadence"
    run_ex
    [ "$status" -ne 0 ]
}

@test "AC1 neg: la palabra certified suelta, sin persona ni fecha, es rechazada" {
    write_ctx "certified" "The Sprint is the core cadence"
    run_ex
    [ "$status" -ne 0 ]
}

# ── AC2: la extracción nunca certifica ────────────────────────────────────────

@test "AC2: --auto-update no produce ninguna fila certified en un glosario nuevo" {
    run_ex --auto-update
    [ "$status" -eq 0 ]
    [ -f "$CTX" ]
    ! grep -qi "certified" "$CTX"
}

@test "AC2: --auto-update no promociona una fila stable a certified" {
    write_ctx "stable" "The Sprint is the core cadence"
    run_ex --auto-update
    [ "$status" -eq 0 ]
    if grep -qi "certified" "$CTX"; then false; fi
    grep -F "| Sprint |" "$CTX" | grep -F "stable"
}

@test "AC2: --export-glossary no produce filas certified" {
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    ! grep -qi "certified" "$CTX"
}

# ── AC3: una fila certified no se degrada ─────────────────────────────────────

@test "AC3: reextraer con --auto-update conserva sin cambios la fila certified" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "The Sprint is the core cadence"
    grep -F "| Sprint |" "$CTX" > "$TMP_DIR/fila-antes.txt"
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" > "$TMP_DIR/fila-despues.txt"
    cmp "$TMP_DIR/fila-antes.txt" "$TMP_DIR/fila-despues.txt"
    ! grep -F "| Sprint |" "$CTX" | grep -F "[REVIEW]"
}

@test "AC3: --export-glossary conserva la fila certified" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "The Sprint is the core cadence"
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "{state: certified, person: Ana, date: 2026-12-02}" "$CTX"
}

@test "AC3: --export-glossary no borra una fila certified que la extracción no menciona" {
    cat > "$CTX" <<'EOF'
# Domain Glossary — t

| Term | Definition | Status |
|------|------------|--------|
| Zeta | Término no mencionado en el texto | {state: certified, person: Ana, date: 2026-12-02} |
EOF
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "| Zeta |" "$CTX" | grep -F "{state: certified, person: Ana, date: 2026-12-02}"
}

@test "AC3 neg: definición distinta en una fila certified pasa a [INCONSISTENT] sin sobrescribir" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Otra definición certificada por Ana"
    add_source_table
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" | grep -F "Otra definición certificada por Ana"
    grep -F "| Sprint |" "$CTX" | grep -F "[INCONSISTENT]"
    ! grep -F "The Sprint is the core cadence" "$CTX"
}

@test "AC3 (R1 P1-1): definición humana distinta de la primera frase y sin cambio real en la fuente se conserva" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Time-boxed iteration of two weeks"
    grep -F "| Sprint |" "$CTX" > "$TMP_DIR/fila-antes.txt"
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" > "$TMP_DIR/fila-despues.txt"
    cmp "$TMP_DIR/fila-antes.txt" "$TMP_DIR/fila-despues.txt"
    ! grep -F "[INCONSISTENT]" "$CTX"
}

@test "AC3 (R1 P1-2): al pasar a [INCONSISTENT] sobreviven persona y fecha" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Otra definición certificada por Ana"
    add_source_table
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" | grep -F "[INCONSISTENT]"
    grep -F "| Sprint |" "$CTX" | grep -F "person: Ana"
    grep -F "| Sprint |" "$CTX" | grep -F "date: 2026-12-02"
}

@test "AC3 (R1 P1-2): una fila [INCONSISTENT] con procedencia cuenta como inconsistent" {
    write_ctx "[INCONSISTENT] {state: certified, person: Ana, date: 2026-12-02}" "Otra definición certificada por Ana"
    run_ex
    [ "$status" -eq 0 ]
    REPORT="$(ls "$OUT"/domain-entity-report-t-*.md)"
    grep -F -- "- Glossary inconsistent: 1" "$REPORT"
    grep -F -- "- Glossary certified: 0" "$REPORT"
}

@test "AC3 (R1 P1-2): --export-glossary conserva persona y fecha en una fila inconsistente" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Otra definición certificada por Ana"
    add_source_table
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" | grep -F "[INCONSISTENT]"
    grep -F "| Sprint |" "$CTX" | grep -F "person: Ana"
    grep -F "Otra definición certificada por Ana" "$CTX"
}

@test "AC4 (R1 P2-1): un glosario exportado con filas stable se cuenta como stable al reextraer" {
    write_ctx "stable" "The Sprint is the core cadence"
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    run_ex
    [ "$status" -eq 0 ]
    REPORT="$(ls "$OUT"/domain-entity-report-t-*.md)"
    grep -F -- "- Glossary stable: 1" "$REPORT"
}

@test "AC4 (R1 P2-1): una fila con estado existing (salida antigua del export) cuenta como stable" {
    write_ctx "existing" "The Sprint is the core cadence"
    run_ex
    [ "$status" -eq 0 ]
    REPORT="$(ls "$OUT"/domain-entity-report-t-*.md)"
    grep -F -- "- Glossary stable: 1" "$REPORT"
    grep -F -- "- Glossary draft: 0" "$REPORT"
}

@test "export (R1 P2-2): --export-glossary no degrada stable ni [INCONSISTENT]" {
    printf '# Domain Glossary — t\n\n| Term | Definition | Status |\n|------|------------|--------|\n| Sprint | The Sprint is the core cadence | stable |\n| Era | Ciclo con nombre | [INCONSISTENT] |\n' > "$CTX"
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" | grep -F "| stable |"
    grep -F "| Era |" "$CTX" | grep -F "[INCONSISTENT]"
}

@test "export (R2 P1-1): --export-glossary no asciende a stable una fila [REVIEW] ni draft, y no escribe existing" {
    printf '\nThe Backlog holds PBIs. Backlog refinement happens weekly. The Backlog is ordered.\n' >> "$INPUT_FILE"
    printf '# Domain Glossary — t\n\n| Term | Definition | Status |\n|------|------------|--------|\n| Backlog | Ordered list of work | [REVIEW] |\n| Sprint | The Sprint is the core cadence | {state: draft} |\n' > "$CTX"
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "| Backlog |" "$CTX" | grep -F "[REVIEW]"
    grep -F "| Sprint |" "$CTX" | grep -F "{state: draft}"
    if grep -F "existing" "$CTX"; then false; fi
    OUT="$TMP_DIR/output2"
    run_ex
    [ "$status" -eq 0 ]
    REPORT="$(ls "$OUT"/domain-entity-report-t-*.md)"
    grep -F -- "- Glossary stable: 0" "$REPORT"
    grep -F -- "- Glossary certified: 0" "$REPORT"
    grep -E -- "- Glossary draft: [2-9]" "$REPORT"
}

@test "certify (R2 P2-1): una definición con \\| no se trunca al certificar" {
    printf '# Domain Glossary — t\n\n| Term | Definition | Status |\n|------|------------|--------|\n| Sprint | Iteration a \\| b | stable |\n' > "$CTX"
    run python3 "$SCRIPT" --project t --context "$CTX" --certify Sprint --person Ana --date 2026-12-02
    [ "$status" -eq 0 ]
    grep -F '| Sprint | Iteration a \| b | {state: certified, person: Ana, date: 2026-12-02} |' "$CTX"
}

@test "inconsistent (R2 P2-1): marcar [INCONSISTENT] conserva una definición con \\|" {
    printf '# Domain Glossary — t\n\n| Term | Definition | Status |\n|------|------------|--------|\n| Sprint | Iteration a \\| b | {state: certified, person: Ana, date: 2026-12-02} |\n' > "$CTX"
    add_source_table
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F '| Sprint | Iteration a \| b | [INCONSISTENT] {state: certified, person: Ana, date: 2026-12-02} |' "$CTX"
}

@test "AC3 (R2 P2-2): una tabla Term|Mentions|Definition no toma las menciones como definición" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Time-boxed iteration of two weeks"
    printf '\n| Term | Mentions | Definition | Status |\n|------|----------|------------|--------|\n| Sprint | 3 | Time-boxed iteration of two weeks | certified |\n' >> "$INPUT_FILE"
    run_ex --auto-update
    [ "$status" -eq 0 ]
    ! grep -F "[INCONSISTENT]" "$CTX"
}

@test "AC3 neg: sin --auto-update el fichero no se toca aunque la definición difiera" {
    write_ctx "{state: certified, person: Ana, date: 2026-12-02}" "Otra definición certificada por Ana"
    cp "$CTX" "$TMP_DIR/antes.md"
    run_ex
    [ "$status" -eq 0 ]
    cmp "$CTX" "$TMP_DIR/antes.md"
}

# ── AC4: el informe cuenta por estado ─────────────────────────────────────────

@test "AC4: el informe cuenta los términos del glosario por estado" {
    cat > "$CTX" <<'EOF'
# Domain Glossary — t

| Term | Definition | Status |
|------|------------|--------|
| Sprint | The Sprint is the core cadence | {state: certified, person: Ana, date: 2026-12-02} |
| Era | Ciclo con nombre | stable |
| PBI | Elemento de backlog | [REVIEW] |
| Zeta | Otro | [INCONSISTENT] |
EOF
    run_ex
    [ "$status" -eq 0 ]
    REPORT="$(ls "$OUT"/domain-entity-report-t-*.md)"
    grep -F -- "- Glossary certified: 1" "$REPORT"
    grep -F -- "- Glossary stable: 1" "$REPORT"
    grep -F -- "- Glossary draft: 1" "$REPORT"
    grep -F -- "- Glossary inconsistent: 1" "$REPORT"
}

# ── Skill: cita el formato de origen ──────────────────────────────────────────

@test "skill: documenta el estado certified y cita el formato SKOS de SaviaDomains" {
    grep -q "certified" "$SKILL"
    grep -q "SaviaDomains" "$SKILL"
    grep -q "state: certified, person" "$SKILL"
}

@test "inconsistent (R1 P2-2): marcar [INCONSISTENT] conserva las columnas extra" {
    printf '# Domain Glossary — t\n\n| Term | Definition | Status | Notes |\n|------|------------|--------|-------|\n| Sprint | Iteration a | {state: certified, person: Ana, date: 2026-12-02} | nota-uno |\n' > "$CTX"
    add_source_table
    run_ex --auto-update
    [ "$status" -eq 0 ]
    grep -F '| Sprint | Iteration a | [INCONSISTENT] {state: certified, person: Ana, date: 2026-12-02} | nota-uno |' "$CTX"
}

@test "export (R1 nit): una fila previa de dos columnas se exporta como [REVIEW], no con la celda vacía" {
    printf '# Domain Glossary — t\n\n| Term | Definition |\n|------|------------|\n| Sprint | The Sprint is the core cadence |\n' > "$CTX"
    run_ex --export-glossary
    [ "$status" -eq 0 ]
    grep -F "| Sprint |" "$CTX" | grep -F "[REVIEW]"
}

@test "skill (R1 P2-3): describe el disparador real de [INCONSISTENT] y que conserva el estado certified" {
    grep -F "explícita" "$SKILL"
    grep -F "{state: certified, person, date}" "$SKILL"
}
