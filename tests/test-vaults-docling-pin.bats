#!/usr/bin/env bats
# Worker de extracción de Savia Files: docling queda en la versión mínima que
# exige la subida de transformers (GHSA-p9cj-vqc4-6qf6).
# docling-slim 2.143.0 pide huggingface-hub<2; 2.143.1 es la primera que admite 2.x.
# Al subir docling a propósito, actualizar DOCLING_MIN aquí.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
FILES="$ROOT/projects/savia-vaults/workers/files"
DOCLING_MIN="2.143.1"

# Versión fijada de un paquete en un fichero de requisitos.
pin() { sed -n "s/^$2==\([0-9.]*\).*/\1/p" "$1"; }

@test "requirements.in fija docling en la primera versión que admite hub 2.x" {
  [ "$(pin "$FILES/requirements.in" docling)" = "$DOCLING_MIN" ]
}

@test "constraints.txt fija docling y docling-slim en esa versión" {
  [ "$(pin "$FILES/constraints.txt" docling)" = "$DOCLING_MIN" ]
  [ "$(pin "$FILES/constraints.txt" docling-slim)" = "$DOCLING_MIN" ]
}

@test "requirements.lock fija docling y docling-slim en esa versión" {
  [ "$(pin "$FILES/requirements.lock" docling)" = "$DOCLING_MIN" ]
  [ "$(pin "$FILES/requirements.lock" docling-slim)" = "$DOCLING_MIN" ]
}
