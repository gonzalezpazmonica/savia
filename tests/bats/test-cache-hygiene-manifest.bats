#!/usr/bin/env bats

setup() {
    snapshot="$BATS_TEST_TMPDIR/snapshot"
    printf '# snapshot\n' > "$snapshot"
}

@test "check rechaza un manifiesto inexistente" {
    run env CACHE_PREFIX_MANIFEST="$BATS_TEST_TMPDIR/missing" bash scripts/cache-hygiene.sh check --out "$snapshot"
    [ "$status" -eq 2 ]
    [[ "$output" != *"prefijo estable"* ]]
}

@test "check rechaza un manifiesto sin rutas activas" {
    printf '# comentario\n  \n' > "$BATS_TEST_TMPDIR/manifest"
    run env CACHE_PREFIX_MANIFEST="$BATS_TEST_TMPDIR/manifest" bash scripts/cache-hygiene.sh check --out "$snapshot"
    [ "$status" -eq 2 ]
    [[ "$output" != *"prefijo estable"* ]]
}

@test "check rechaza un error de lectura del manifiesto" {
    printf 'CLAUDE.md\n' > "$BATS_TEST_TMPDIR/manifest"
    mkdir "$BATS_TEST_TMPDIR/bin"
    printf '#!/bin/sh\nexit 2\n' > "$BATS_TEST_TMPDIR/bin/grep"
    chmod +x "$BATS_TEST_TMPDIR/bin/grep"
    run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" CACHE_PREFIX_MANIFEST="$BATS_TEST_TMPDIR/manifest" bash scripts/cache-hygiene.sh check --out "$snapshot"
    [ "$status" -eq 2 ]
    [[ "$output" != *"prefijo estable"* ]]
}

# §5.2: el manifest del repo debe describir el prefijo que cargan los dos frontends.
# Repo de juguete: el script resuelve su raíz desde su propia ubicación.
fixture_repo() {
    repo="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$repo/scripts" "$repo/config" "$repo/docs"
    cp scripts/cache-hygiene.sh "$repo/scripts/"
    printf 'a\n' > "$repo/A.md"
    printf '@docs/imported.md\n' > "$repo/CLAUDE.md"
    printf 'c\n' > "$repo/docs/core.md"
    printf 'i\n' > "$repo/docs/imported.md"
    printf '{"instructions":["A.md","CLAUDE.md","docs/core.md"]}\n' > "$repo/opencode.json"
    printf '%s\n' '# manifest' A.md CLAUDE.md docs/core.md docs/imported.md > "$repo/config/cache-prefix.txt"
}

validate_fixture() {
    run env -u CACHE_PREFIX_MANIFEST bash "$repo/scripts/cache-hygiene.sh" --validate
}

@test "validate acepta instructions en orden y las importaciones al final" {
    fixture_repo
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate rechaza una instruction ausente del manifest" {
    fixture_repo
    printf '%s\n' A.md CLAUDE.md docs/imported.md > "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"docs/core.md"* ]]
}

@test "validate rechaza un orden distinto del de instructions" {
    fixture_repo
    printf '%s\n' CLAUDE.md A.md docs/core.md docs/imported.md > "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"orden"* ]]
}

@test "validate rechaza una importacion de CLAUDE.md ausente del manifest" {
    fixture_repo
    printf '%s\n' A.md CLAUDE.md docs/core.md > "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"docs/imported.md"* ]]
}

@test "validate falla cerrado con opencode.json ilegible o sin instructions" {
    fixture_repo
    printf '{roto\n' > "$repo/opencode.json"
    validate_fixture
    [ "$status" -eq 1 ]
    printf '{}\n' > "$repo/opencode.json"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" != *"validate: OK"* ]]
}

# MEMORY.md cambia con cada guardado. El import de CLAUDE.md es decisión de la
# operadora: se declara como excepción por ruta exacta, nunca se calla.
DECLARED=".claude/external-memory/auto/MEMORY.md"

@test "validate declara la excepción de MEMORY.md con ruta y motivo" {
    fixture_repo
    printf '@%s\n' "$DECLARED" >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXCEPCION $DECLARED"* ]]
    [[ "$output" == *"cambia con cada guardado"* ]]
    [[ "$output" == *"validate: OK"*"1 excepción declarada"* ]]
}

@test "validate rechaza un MEMORY.md en otra ruta y sigue mostrando la excepción" {
    fixture_repo
    printf '@%s\n@docs/MEMORY.md\n' "$DECLARED" >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL"*"docs/MEMORY.md"* ]]
    [[ "$output" == *"EXCEPCION $DECLARED"* ]]
    [[ "$output" != *"validate: OK"* ]]
}

@test "validate rechaza un MEMORY.md importado en mitad de una línea" {
    fixture_repo
    printf 'Ver @notas/MEMORY.md antes de seguir.\n' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"notas/MEMORY.md"* ]]
}

@test "validate rechaza otra fuente mutable aunque esté en el manifest" {
    fixture_repo
    for src in data/estado.md output/informe.md .claude/external-memory/auto/otro.md; do
        fixture_repo
        mkdir -p "$repo/$(dirname "$src")"
        printf 'm\n' > "$repo/$src"
        printf '@%s\n' "$src" >> "$repo/CLAUDE.md"
        printf '%s\n' "$src" >> "$repo/config/cache-prefix.txt"
        validate_fixture
        [ "$status" -eq 1 ]
        [[ "$output" == *"FAIL fuente mutable"*"$src"* ]]
    done
}

@test "validate del repo real muestra la excepción declarada" {
    run env -u CACHE_PREFIX_MANIFEST bash scripts/cache-hygiene.sh --validate
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXCEPCION $DECLARED"* ]]
}
