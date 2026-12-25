#!/usr/bin/env bats
# S27: una spec cuya falta ya está en main pero sigue en APPROVED no desaparece
# de la cola sin que conste que le queda graduarse.

@test "S27 nombra como pendientes de graduar las cerradas que siguen en APPROVED" {
    action="$(jq -r '.. | objects | select(.title? == "Revisión de graduación de lo ya entregado") | .action' \
        docs/propuestas/planning-state.json)"
    [ -n "$action" ]
    closed="$(grep -o 'Ya en main y fuera de la cola:.*SE-456 a (#1675)' <<<"$action")" || skip "S27 ya no retira restos"
    grad="$(grep -o 'Pendientes solo de graduar:[^.]*' <<<"$action" || true)"
    missing=""
    for id in $(grep -oE 'SE-[0-9]+' <<<"$closed" | sort -u); do
        head -n 12 docs/specs/"$id"-*.spec.md | grep -qE '^(\*\*Status:\*\*|status:) *APPROVED' || continue
        [[ "$grad" == *"$id"* ]] || missing="$missing $id"
    done
    echo "sin graduar y sin mencionar:$missing"
    [ -z "$missing" ]
}
