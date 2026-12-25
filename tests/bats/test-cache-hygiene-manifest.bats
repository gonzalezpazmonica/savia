#!/usr/bin/env bats
# Ref: SPEC-055 (calidad) · docs/specs/SE-371-cache-hygiene.spec.md §5.2

SCRIPT="scripts/cache-hygiene.sh"

setup() {
    set -uo pipefail
    snapshot="$BATS_TEST_TMPDIR/snapshot"
    printf '# snapshot\n' > "$snapshot"
}

teardown() {
    cd "$BATS_TEST_DIRNAME/../.."
    find "$BATS_TEST_TMPDIR" -mindepth 1 -depth -delete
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

# Claude Code carga un import en cualquier posición de la línea, no solo al inicio.
assert_declared_printed() {
    fixture_repo
    printf '%s\n' "$1" >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXCEPCION $DECLARED"* ]]
    [[ "$output" == *"1 excepción declarada"* ]]
}

@test "validate declara la excepción importada en mitad de línea" {
    assert_declared_printed "Memoria: @$DECLARED"
}

@test "validate declara la excepción importada en lista o con sangría" {
    assert_declared_printed "- @$DECLARED"
    assert_declared_printed "    @$DECLARED"
}

@test "validate rechaza una fuente mutable importada en mitad de línea o con sangría" {
    for line in 'Ver @data/estado.md' '  @output/x.md' '- @data/estado.' \
                'Estado (@data/estado.md).'; do
        fixture_repo
        printf '%s\n' "$line" >> "$repo/CLAUDE.md"
        validate_fixture
        [ "$status" -eq 1 ]
        [[ "$output" == *"FAIL fuente mutable"* ]]
    done
}

@test "validate rechaza un import en mitad de línea ausente del manifest" {
    fixture_repo
    printf 'Ver @docs/otro.md, y sigue.\n' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"ausente del manifest: docs/otro.md"* ]]
}

@test "validate rechaza un MEMORY.md importado pegado a otra palabra" {
    fixture_repo
    printf 'ver:x@notas/MEMORY.md\n' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"notas/MEMORY.md"* ]]
}

@test "validate no toma por rutas las menciones, los correos ni el código" {
    fixture_repo
    printf '%s\n' 'Pregunta a @usuario o a @org/equipo.' 'Correo: a@ejemplo.com' \
        'NO usar `@data/x.md`.' '```' '@output/y.md' '```' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate no deja que unas comillas triples sueltas oculten un import" {
    fixture_repo
    printf '%s\n' 'Escribe ``` para abrir código.' '@data/estado.md' '```' 'x' '```' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"data/estado.md"* ]]
}

@test "validate rechaza una regla de .claude/rules ausente del manifest" {
    fixture_repo
    mkdir -p "$repo/.claude/rules/domain"
    printf -- '---\nname: r\n---\nr\n' > "$repo/.claude/rules/domain/r.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"ausente del manifest: .claude/rules/domain/r.md"* ]]
    printf '.claude/rules/domain/r.md\n' >> "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate no exige reglas condicionales por paths ni locales gitignored" {
    fixture_repo
    git -C "$repo" init -q
    printf '.claude/rules/*.local.md\n' > "$repo/.gitignore"
    mkdir -p "$repo/.claude/rules"
    printf -- '---\npaths:\n  - "src/**"\n---\nr\n' > "$repo/.claude/rules/cond.md"
    printf 'l\n' > "$repo/.claude/rules/pm.local.md"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate contrasta el manifest del repo aunque se pase por ruta relativa" {
    fixture_repo
    printf '%s\n' CLAUDE.md A.md docs/core.md docs/imported.md > "$repo/config/cache-prefix.txt"
    cd "$repo"
    run env CACHE_PREFIX_MANIFEST=config/cache-prefix.txt bash scripts/cache-hygiene.sh --validate
    [ "$status" -eq 1 ]
    [[ "$output" == *"orden"* ]]
}

@test "la spec SE-371 §5.1 no lista paths ajenos al manifest" {
    section="$(sed -n '/^### 5\.1 /,/^### 5\.2 /p' docs/specs/SE-371-cache-hygiene.spec.md)"
    [[ "$section" == *"config/cache-prefix.txt"* ]]
    stale=""
    while IFS= read -r p; do
        grep -qxF "$p" config/cache-prefix.txt || stale="$stale $p"
    done < <(sed -n '/^```/,/^```/{/^```/!p}' <<<"$section")
    echo "obsoletos:$stale"
    [ -z "$stale" ]
}

# Claude Code sigue los imports de los ficheros importados, relativos a quien importa.
@test "validate rechaza un import indirecto ausente del manifest" {
    fixture_repo
    printf 'Ver @hondo.md\n' >> "$repo/docs/imported.md"
    printf 'h\n' > "$repo/docs/hondo.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"ausente del manifest: docs/hondo.md"* ]]
    printf 'docs/hondo.md\n' >> "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate rechaza una fuente mutable importada a dos saltos y termina ante un ciclo (boundary)" {
    fixture_repo
    mkdir -p "$repo/data"
    printf 'm\n' > "$repo/data/estado.md"
    printf '@hondo.md\n' >> "$repo/docs/imported.md"
    printf '@imported.md\n@../data/estado.md\n' > "$repo/docs/hondo.md"
    printf 'docs/hondo.md\n' >> "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"FAIL fuente mutable en el prefijo: data/estado.md"* ]]
}

@test "validate no exige imports indirectos locales gitignored ni nonexistent" {
    fixture_repo
    git -C "$repo" init -q
    printf '*.local.md\n' > "$repo/.gitignore"
    printf '@yo.local.md\n@no-existe.md\n' >> "$repo/docs/imported.md"
    printf 'l\n' > "$repo/docs/yo.local.md"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "validate rechaza un import con ancla ausente del manifest (missing)" {
    fixture_repo
    printf 'o\n' > "$repo/docs/otro.md"
    printf '@docs/otro.md#seccion\n' >> "$repo/CLAUDE.md"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"ausente del manifest: docs/otro.md"* ]]
    printf 'docs/otro.md\n' >> "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 0 ]
}

@test "snapshot y check dan por estable un prefijo sin cambios" {
    fixture_repo
    run env -u CACHE_PREFIX_MANIFEST bash "$repo/$SCRIPT" snapshot --out "$snapshot"
    [ "$status" -eq 0 ]
    run env -u CACHE_PREFIX_MANIFEST bash "$repo/$SCRIPT" check --out "$snapshot"
    [ "$status" -eq 0 ]
    [[ "$output" == *"prefijo estable"* ]]
}

@test "check falla y nombra el fichero mutado (cmd_check, file_hash)" {
    fixture_repo
    run env -u CACHE_PREFIX_MANIFEST bash "$repo/$SCRIPT" snapshot --out "$snapshot"
    [ "$status" -eq 0 ]
    printf 'cambio\n' >> "$repo/A.md"
    run env -u CACHE_PREFIX_MANIFEST bash "$repo/$SCRIPT" check --out "$snapshot"
    [ "$status" -eq 1 ]
    [[ "$output" == *"MUTATED A.md"* ]]
}

@test "validate rechaza un manifest_paths vacío (empty, cmd_validate)" {
    fixture_repo
    printf '# nada\n' > "$repo/config/cache-prefix.txt"
    validate_fixture
    [ "$status" -eq 1 ]
    [[ "$output" == *"manifest sin paths"* ]]
}
