#!/usr/bin/env bats
# Hallazgos no bloqueantes de la revisión r1 del tren a.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PKG="$BATS_TEST_TMPDIR/pkg"
  mkdir -p "$PKG"
}

# El código de salida de una función se trunca a módulo 256: 256 fallos no pueden contar como cero.
@test "256 enlaces simbolicos en el paquete: la comprobacion de recorrido falla" {
  for i in $(seq 1 256); do ln -s /etc/hostname "$PKG/l$i"; done
  run bash -c 'source <(sed "/^main \"\$@\"\$/d" "$1"); check_traversable "$2"' _ \
    "$ROOT/scripts/exit-independence-verify.sh" "$PKG"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Symbolic link"* ]]
}

@test "paquete sin enlaces: la comprobacion de recorrido pasa" {
  echo x > "$PKG/a.md"
  run bash -c 'source <(sed "/^main \"\$@\"\$/d" "$1"); check_traversable "$2"' _ \
    "$ROOT/scripts/exit-independence-verify.sh" "$PKG"
  [ "$status" -eq 0 ]
}

@test "docs/propuestas no conserva el parche que ya esta aplicado en el hook" {
  [ ! -e "$ROOT/docs/propuestas/sensitive-tracking-fail-closed-file-path.patch" ]
}
