#!/usr/bin/env bats
# SE-442 resto c — alertas Scorecard PinnedDependencies (#72-#75, #77): imagenes base por digest
# y paquetes globales de npm con version exacta en los Dockerfiles de pruebas.
# Alerta CodeQL py/insecure-protocol (#13): el cliente TLS del test fija TLS 1.2 como minimo.
# Ref: docs/evidence/graduacion-s27/SE-442-alertas.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
DOCKERFILES=(docker/savia-test/Dockerfile tests/pentest-lab/mock-metadata/Dockerfile
  tests/pentest-lab/mock-servers/Dockerfile tests/pentest-lab/mock-tls-bad/Dockerfile)

# FROM sin digest sha256 de 64 hex, uno por linea. Fail-closed: fichero ilegible
# o sin ningun FROM -> estado 2 (un detector que no inspecciona nada no aprueba).
from_sin_digest() {
  local froms rc=0
  [ -r "$1" ] || { echo "ilegible: $1" >&2; return 2; }
  froms=$(grep -E '^FROM[[:space:]]' "$1") || rc=$?
  [ "$rc" -eq 0 ] || { echo "sin FROM: $1" >&2; return 2; }
  grep -vE '@sha256:[0-9a-f]{64}([[:space:]]|$)' <<< "$froms" || [ $? -eq 1 ]
}

@test "todo FROM de los Dockerfiles de pruebas lleva digest sha256" {
  local bad="" f out
  for f in "${DOCKERFILES[@]}"; do
    out="$(from_sin_digest "$ROOT/$f")" || { echo "detector fallo en $f"; false; }
    [ -z "$out" ] || bad+="$(sed "s|^|$f: |" <<< "$out")"$'\n'
  done
  [ -z "$bad" ] || { echo "$bad"; false; }
}

@test "npm install -g de docker/savia-test lleva version exacta" {
  run grep -E 'npm install -g' "$ROOT/docker/savia-test/Dockerfile"
  [ "$status" -eq 0 ]
  run bash -c "grep -E 'npm install -g' '$ROOT/docker/savia-test/Dockerfile' | grep -vE '@[0-9]+\.[0-9]+\.[0-9]+'"
  [ -z "$output" ]
}

@test "el detector marca un FROM sin digest (fixture)" {
  d="$(mktemp -d "$BATS_TEST_TMPDIR/df.XXXXXX")"
  printf 'FROM ubuntu:22.04\n' > "$d/Dockerfile"
  run from_sin_digest "$d/Dockerfile"
  [ -n "$output" ]
}

@test "el detector falla cerrado ante un Dockerfile inexistente" {
  run from_sin_digest "$BATS_TEST_TMPDIR/no-existe/Dockerfile"
  [ "$status" -ne 0 ]
}

@test "el detector falla cerrado ante un Dockerfile sin ningun FROM" {
  printf '# vacio\nRUN true\n' > "$BATS_TEST_TMPDIR/Dockerfile"
  run from_sin_digest "$BATS_TEST_TMPDIR/Dockerfile"
  [ "$status" -ne 0 ]
}

@test "el detector acepta un FROM con digest y devuelve 0 sin salida" {
  printf 'FROM ubuntu:22.04@sha256:%s\n' "$(printf 'a%.0s' {1..64})" > "$BATS_TEST_TMPDIR/Dockerfile"
  run from_sin_digest "$BATS_TEST_TMPDIR/Dockerfile"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "py/insecure-protocol: el contexto TLS del test de integracion fija TLS 1.2 minimo" {
  run grep -n 'minimum_version = ssl.TLSVersion.TLSv1_2' "$ROOT/scripts/tests/test_integration_specs.py"
  [ "$status" -eq 0 ]
}
