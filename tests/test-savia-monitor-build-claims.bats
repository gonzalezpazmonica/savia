#!/usr/bin/env bats
# SE-466: lo que el CHANGELOG afirma de la compilación de savia-monitor tiene que
# decir hasta dónde llega. `cargo check` analiza tipos sin enlazar, y en una
# máquina sin las cabeceras GTK/WebKit/dbus solo pasa con ficheros .pc de stub.
# Un «cargo check pasa» a secas se lee como «compila», y la PR #1689 se
# contradijo así (revisión de corrección, P1-1). Si el fragmento menciona
# `cargo check`, debe decir que no se enlazó y que `cargo build` sigue sin verificar.
# MONITOR_CHANGELOG_FRAGMENT permite pasar el test sobre otro fragmento.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
FRAG="${MONITOR_CHANGELOG_FRAGMENT:-$ROOT/CHANGELOG.d/se466-deps-monitor-cargolock.md}"

@test "el fragmento existe" {
  [ -f "$FRAG" ]
}

@test "si cita cargo check, dice que no se enlazó" {
  grep -q "cargo check" "$FRAG" || return 0
  run grep -Eiq 'sin enlazar|no se ha enlazado|no enlaza' "$FRAG"
  [ "$status" -eq 0 ]
}

@test "si cita cargo check, dice que usó stubs de pkg-config" {
  grep -q "cargo check" "$FRAG" || return 0
  run grep -Eiq 'stub' "$FRAG"
  [ "$status" -eq 0 ]
}

@test "si cita cargo check, deja cargo build como pendiente" {
  grep -q "cargo check" "$FRAG" || return 0
  run grep -Eiq 'cargo build[^.]*(pendiente|sin verificar|no verificado|falta)|(pendiente|sin verificar|no verificado|falta)[^.]*cargo build' "$FRAG"
  [ "$status" -eq 0 ]
}
