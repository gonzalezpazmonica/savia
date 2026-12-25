#!/usr/bin/env bats
# Ref: docs/specs/SE-371-cache-hygiene.spec.md
# S27: una spec cuya falta ya está en main pero sigue en APPROVED no desaparece
# de la cola sin que conste que le queda graduarse.

setup() {
    set -uo pipefail
    fx="$(mktemp -d "$BATS_TEST_TMPDIR/s27.XXXXXX")"
    mkdir -p "$fx/specs"
}

teardown() {
    find "$fx" -depth -delete
}

# 0 sin faltas · 1 spec sin mencionar · 2 sin acción S27 · 3 sin la frase de retirada
pendientes() {
    local state="$1" specs="$2" action closed grad id head missing=""
    action="$(jq -r '.. | objects | select(.title? == "Revisión de graduación de lo ya entregado") | .action' \
        "$state")" || return 2
    [ -n "$action" ] || return 2
    closed="$(grep -o 'Ya en main y fuera de la cola:.*SE-456 a (#1675)' <<<"$action")" || return 0
    grad="$(grep -o 'Pendientes solo de graduar:[^.]*' <<<"$action" || true)"
    for id in $(grep -oE 'SE-[0-9]+' <<<"$closed" | sort -u); do
        head="$(head -n 12 "$specs/$id"-*.spec.md)" || continue
        grep -qE '^(\*\*Status:\*\*|status:) *APPROVED' <<<"$head" || continue
        [[ "$grad" == *"$id"* ]] || missing="$missing $id"
    done
    echo "sin graduar y sin mencionar:$missing"
    [ -z "$missing" ]
}

fixture_state() {
    jq -n --arg a "$1" '{s: [{title: "Revisión de graduación de lo ya entregado", action: $a}]}' >"$fx/state.json"
}

fixture_spec() {
    printf -- '---\nstatus: %s\n---\n' "$2" >"$fx/specs/$1-x.spec.md"
}

@test "S27 nombra como pendientes de graduar las cerradas que siguen en APPROVED" {
    run pendientes docs/propuestas/planning-state.json docs/specs
    echo "$output"
    [ "$status" -eq 0 ]
    [[ "$output" == *"sin graduar y sin mencionar:"* ]]
}

@test "acepta una cerrada en APPROVED mencionada como pendiente de graduar" {
    fixture_spec SE-900 APPROVED
    fixture_state 'Ya en main y fuera de la cola: SE-900 a (#1). Pendientes solo de graduar: SE-900.'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 0 ]
}

@test "acepta una cerrada ya IMPLEMENTED sin mención" {
    fixture_spec SE-900 IMPLEMENTED
    fixture_state 'Ya en main y fuera de la cola: SE-900 a (#1).'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 0 ]
}

@test "falla si una cerrada en APPROVED falta en los pendientes" {
    fixture_spec SE-900 APPROVED
    fixture_state 'Ya en main y fuera de la cola: SE-900 a (#1). Pendientes solo de graduar: ninguna.'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 1 ]
    [[ "$output" == *"SE-900"* ]]
}

@test "falla si la lista reescrita deja una cerrada sin mencionar, sin saltarse" {
    fixture_spec SE-901 APPROVED
    fixture_state 'Ya en main y fuera de la cola: SE-901 §2.3 (#2). Pendientes solo de graduar: ninguna.'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 1 ]
    [[ "$output" == *"SE-901"* ]]
}

@test "falla con error si desaparece la frase de retirada (missing)" {
    fixture_state 'Retirado de la cola: SE-900.'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 3 ]
}

@test "falla con error ante una acción vacía (empty)" {
    fixture_state ''
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 2 ]
}

@test "falla con error ante un planning-state nonexistent" {
    run pendientes "$fx/no-hay.json" "$fx/specs"
    [ "$status" -eq 2 ]
}

@test "no atribuye a la retirada los ids de la frase siguiente (boundary)" {
    fixture_spec SE-902 APPROVED
    fixture_state 'Ya en main y fuera de la cola: SE-900 a (#1). Slice SE-902: otra cosa.'
    run pendientes "$fx/state.json" "$fx/specs"
    [ "$status" -eq 0 ]
}
