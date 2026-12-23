#!/usr/bin/env bats
# Worker de extracción de Savia Files: docling no baja de la versión mínima que
# exige la subida de transformers (GHSA-p9cj-vqc4-6qf6).
# docling-slim 2.143.0 pide huggingface-hub<2; 2.143.1 es la primera que admite 2.x.
# Se compara con un mínimo: una subida posterior (p. ej. de seguridad) pasa.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
FILES="$ROOT/projects/savia-vaults/workers/files"
DOCLING_MIN="2.143.1"

# Versión fijada de un paquete en un fichero de requisitos.
pin() { sed -n "s/^$2==\([0-9.]*\).*/\1/p" "$1"; }

# Sale 0 si el paquete $2 está fijado en $1 con versión >= DOCLING_MIN.
pin_at_least() {
  local v
  v="$(pin "$1" "$2")"
  [ -n "$v" ] || { echo "$2 sin fijar en $1"; return 1; }
  [ "$(printf '%s\n%s\n' "$DOCLING_MIN" "$v" | sort -V | head -n1)" = "$DOCLING_MIN" ] \
    || { echo "$2 $v < $DOCLING_MIN"; return 1; }
}

@test "requirements.in fija docling en la mínima que admite hub 2.x o posterior" {
  pin_at_least "$FILES/requirements.in" docling
}

@test "constraints.txt fija docling y docling-slim sin bajar del mínimo" {
  pin_at_least "$FILES/constraints.txt" docling
  pin_at_least "$FILES/constraints.txt" docling-slim
}

@test "requirements.lock fija docling y docling-slim sin bajar del mínimo" {
  pin_at_least "$FILES/requirements.lock" docling
  pin_at_least "$FILES/requirements.lock" docling-slim
}

@test "negativo: una versión bajo el mínimo falla" {
  printf 'docling==2.143.0\n' > "$BATS_TEST_TMPDIR/req"
  run pin_at_least "$BATS_TEST_TMPDIR/req" docling
  [ "$status" -ne 0 ]
  [[ "$output" == *"2.143.0 < 2.143.1"* ]]
}

@test "negativo: un paquete sin fijar falla" {
  printf 'docling>=2.143.1\n' > "$BATS_TEST_TMPDIR/req"
  run pin_at_least "$BATS_TEST_TMPDIR/req" docling
  [ "$status" -ne 0 ]
}

@test "una versión posterior pasa" {
  printf 'docling==2.200.0\n' > "$BATS_TEST_TMPDIR/req"
  run pin_at_least "$BATS_TEST_TMPDIR/req" docling
  [ "$status" -eq 0 ]
}
