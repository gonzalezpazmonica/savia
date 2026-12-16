#!/usr/bin/env bats
# Audit orquestador-entorno: PROJECT_ROOT no redirige ejecucion; inline-prompt confinado a AGENTS_DIR.
H="bash scripts/savia-orchestrator-helper.sh"

setup() { TMPD="$(mktemp -d)"; }
teardown() { rm -rf "$TMPD"; }

@test "mode ignora PROJECT_ROOT y el antiguo bypass: no ejecuta savia-env.sh ajeno" {
    mkdir -p "$TMPD/scripts"
    printf '#!/bin/bash\ntouch "%s/EJECUTADO"\necho yes\n' "$TMPD" > "$TMPD/scripts/savia-env.sh"
    run env -u PROJECT_ROOT $H mode
    [ "$status" -eq 0 ]
    esperado="$output"
    [[ "$esperado" == "fan-out" || "$esperado" == "single-shot" ]]
    run env PROJECT_ROOT="$TMPD" $H mode
    [ "$status" -eq 0 ]
    [ "$output" = "$esperado" ]
    [ ! -e "$TMPD/EJECUTADO" ]
    run env PROJECT_ROOT="$TMPD" SAVIA_HELPER_TRUST_PROJECT_ROOT=1 $H mode
    [ "$status" -eq 0 ]
    [ "$output" = "$esperado" ]
    [ ! -e "$TMPD/EJECUTADO" ]
}

@test "helper copiado a otro arbol usa el savia-env.sh de ese arbol (raiz por ubicacion)" {
    mkdir -p "$TMPD/scripts"
    cp scripts/savia-orchestrator-helper.sh "$TMPD/scripts/"
    printf '#!/bin/bash\ntouch "%s/EJECUTADO"\n[ "$1" = has-task-fan-out ] && echo yes\n' "$TMPD" > "$TMPD/scripts/savia-env.sh"
    run bash "$TMPD/scripts/savia-orchestrator-helper.sh" mode
    [ "$status" -eq 0 ]
    [ "$output" = "fan-out" ]
    [ -e "$TMPD/EJECUTADO" ]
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

@test "wrap rechaza estado que es symlink (caso Codex P1) y no filtra el destino" {
    printf 'SECRETO\n' > "$TMPD/externo.txt"
    ln -s "$TMPD/externo.txt" "$TMPD/estado.txt"
    run env SAVIA_HELPER_STATE_DIR="$TMPD" $H wrap demo "$TMPD/estado.txt"
    [ "$status" -ne 0 ]
    [[ "$output" != *SECRETO* ]]
    [[ "$output" == *symlink* ]]
}

@test "wrap rechaza estado fuera del directorio de estado" {
    mkdir -p "$TMPD/estado" "$TMPD/fuera"
    printf 'SECRETO\n' > "$TMPD/fuera/x.txt"
    run env SAVIA_HELPER_STATE_DIR="$TMPD/estado" $H wrap demo "$TMPD/fuera/x.txt"
    [ "$status" -ne 0 ]
    [[ "$output" != *SECRETO* ]]
}

@test "wrap rechaza directorio intermedio symlink hacia fuera" {
    mkdir -p "$TMPD/estado" "$TMPD/fuera"
    printf 'SECRETO\n' > "$TMPD/fuera/x.txt"
    ln -s "$TMPD/fuera" "$TMPD/estado/d"
    run env SAVIA_HELPER_STATE_DIR="$TMPD/estado" $H wrap demo "$TMPD/estado/d/x.txt"
    [ "$status" -ne 0 ]
    [[ "$output" != *SECRETO* ]]
}

@test "wrap legitimo dentro del estado sigue funcionando" {
    printf 'hola\n' > "$TMPD/raw.txt"
    run env SAVIA_HELPER_STATE_DIR="$TMPD" $H wrap demo "$TMPD/raw.txt"
    [ "$status" -eq 0 ]
    [[ "$output" == *'"agent": "demo"'* ]]
    [[ "$output" == *hola* ]]
    cd "$TMPD" && run bash "$BATS_TEST_DIRNAME/../../scripts/savia-orchestrator-helper.sh" wrap demo raw.txt
    [ "$status" -eq 0 ]
}
