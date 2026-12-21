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
