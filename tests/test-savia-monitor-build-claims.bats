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

# Los comprobadores devuelven 0 solo si el fragmento cumple; los tests los aplican al
# fragmento real y a fragmentos sintéticos que incumplen, para que puedan fallar.
cita_cargo_check() { grep -q "cargo check" "$1"; }
dice_sin_enlazar() { grep -Eiq 'sin enlazar|no se ha enlazado|no enlaza' "$1"; }
dice_stub() { grep -Eiq 'stub' "$1"; }
deja_build_pendiente() {
  grep -Eiq 'cargo build[^.]*(pendiente|sin verificar|no verificado|falta)|(pendiente|sin verificar|no verificado|falta)[^.]*cargo build' "$1"
}

setup() {
  BAD="$BATS_TEST_TMPDIR/bad.md"
  printf 'cargo check pasa.\n' > "$BAD"
}

@test "si cita cargo check, dice que no se enlazó" {
  if cita_cargo_check "$FRAG"; then
    run dice_sin_enlazar "$FRAG"
    [ "$status" -eq 0 ]
  fi
  run dice_sin_enlazar "$BAD"
  [ "$status" -ne 0 ]
}

@test "si cita cargo check, dice que usó stubs de pkg-config" {
  if cita_cargo_check "$FRAG"; then
    run dice_stub "$FRAG"
    [ "$status" -eq 0 ]
  fi
  run dice_stub "$BAD"
  [ "$status" -ne 0 ]
}

@test "si cita cargo check, deja cargo build como pendiente" {
  if cita_cargo_check "$FRAG"; then
    run deja_build_pendiente "$FRAG"
    [ "$status" -eq 0 ]
  fi
  run deja_build_pendiente "$BAD"
  [ "$status" -ne 0 ]
}
