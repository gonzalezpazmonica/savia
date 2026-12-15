#!/usr/bin/env bats
# Audit orquestador-entorno: PROJECT_ROOT no redirige ejecucion; inline-prompt confinado a AGENTS_DIR.
H="bash scripts/savia-orchestrator-helper.sh"

setup() { TMPD="$(mktemp -d)"; }
teardown() { rm -rf "$TMPD"; }

@test "mode ignora PROJECT_ROOT: no ejecuta savia-env.sh ajeno" {
    mkdir -p "$TMPD/scripts"
    printf '#!/bin/bash\ntouch "%s/EJECUTADO"\necho yes\n' "$TMPD" > "$TMPD/scripts/savia-env.sh"
    run env PROJECT_ROOT="$TMPD" $H mode
    [ ! -e "$TMPD/EJECUTADO" ]
}

@test "inline-prompt rechaza ../ fuera de AGENTS_DIR" {
    mkdir -p "$TMPD/agents"
    printf -- '---\n---\nSECRETO\n' > "$TMPD/outside.md"
    run env AGENTS_DIR="$TMPD/agents" $H inline-prompt ../outside
    [ "$status" -ne 0 ]
    [[ "$output" != *SECRETO* ]]
}

@test "inline-prompt rechaza symlink que escapa" {
    mkdir -p "$TMPD/agents"
    printf -- '---\n---\nSECRETO\n' > "$TMPD/outside.md"
    ln -s "$TMPD/outside.md" "$TMPD/agents/x.md"
    run env AGENTS_DIR="$TMPD/agents" $H inline-prompt x
    [ "$status" -ne 0 ]
    [[ "$output" != *SECRETO* ]]
}

@test "inline-prompt legitimo sigue funcionando" {
    mkdir -p "$TMPD/agents"
    printf -- '---\nname: a\n---\nCUERPO\n' > "$TMPD/agents/a.md"
    run env AGENTS_DIR="$TMPD/agents" $H inline-prompt a
    [ "$status" -eq 0 ]
    [[ "$output" == *CUERPO* ]]
}
