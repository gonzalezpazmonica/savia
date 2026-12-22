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

# $1 = nombre de la comprobacion; usa $PKG
run_check() {
  run bash -c 'source <(sed "/^main \"\$@\"\$/d" "$1"); "$2" "$3"' _ \
    "$ROOT/scripts/exit-independence-verify.sh" "$1" "$PKG"
}

@test "256 binarios en el paquete: la comprobacion de formatos falla" {
  for i in $(seq 1 256); do : > "$PKG/f$i.bin"; done
  run_check check_open_formats
  [ "$status" -eq 1 ]
  [[ "$output" == *"Found 256 binary"* ]]
}

@test "256 referencias al runtime de Savia: la comprobacion falla" {
  for i in $(seq 1 256); do echo SAVIA_RUNTIME > "$PKG/f$i.md"; done
  run_check check_no_savia_runtime
  [ "$status" -eq 1 ]
  [[ "$output" == *"Found 256 Savia runtime"* ]]
}

# Secciones (7) e indice (10) tienen un techo fijo de fallos: no llegan a 256,
# pero comparten el contrato 0/1 con las demas.
@test "paquete sin secciones: la comprobacion devuelve 1, no el recuento" {
  run_check check_section_content
  [ "$status" -eq 1 ]
}

@test "indice sin nada de lo exigido: la comprobacion devuelve 1, no el recuento" {
  : > "$PKG/00-index.md"
  run_check check_index_readable
  [ "$status" -eq 1 ]
}

@test "el resultado global cuenta comprobaciones fallidas, no suma recuentos mezclados" {
  # Paquete vacio: fallan secciones, indice y manifiesto.
  run bash "$ROOT/scripts/exit-independence-verify.sh" --package "$PKG"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Result: DEPENDENT — 3 check(s) failed"* ]]
}

@test "los guiones que cita block-sensitive-tracking existen" {
  local ref n=0
  for ref in $(grep -oE 'scripts/[A-Za-z0-9._-]+\.(sh|py)' "$ROOT/.claude/hooks/block-sensitive-tracking.sh" | sort -u); do
    [ -f "$ROOT/$ref" ] || { echo "no existe: $ref"; return 1; }
    n=$((n + 1))
  done
  [ "$n" -gt 0 ]
}
