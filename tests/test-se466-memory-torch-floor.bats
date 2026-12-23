#!/usr/bin/env bats
# SE-466 S2 (memoria): torch sin avisos altos de OSV y sin excepciones que lo cubran.
# 2.11.0 es la primera versión sin GHSA-63cw-57p8-fm3p (corregido en 2.10.0) ni CVE-2026-4538
# (afecta hasta 2.10.0). macOS fija 2.11.0 (admite macOS 11); el resto puede ir por encima.
# Test estático, sin red: mira la fuente, el lock y la línea base.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
SRC="$ROOT/scripts/requirements-memory.in"
LOCK="$ROOT/scripts/requirements-memory.lock.txt"
BASE="$ROOT/docs/security/osv-baseline.json"

# Sale 0 solo si $1 tiene pins de torch y todos son >= 2.11.0 (macOS y resto).
torch_floor() {
  python3 -I - "$1" <<'PY'
import re, sys
pins = re.findall(r"^torch==([0-9]+)\.([0-9]+)\.([0-9]+)", open(sys.argv[1]).read(), re.M)
bad = [".".join(p) for p in pins if tuple(map(int, p)) < (2, 11, 0)]
print("pins:", len(pins), "bajo el mínimo:", bad)
sys.exit(1 if len(pins) < 2 or bad else 0)
PY
}

# Sale 0 solo si ninguna excepción de la línea base $1 cubre un torch.
sin_excepcion_torch() {
  python3 -I -c '
import json, sys
malas = [e["id"] for e in json.load(open(sys.argv[1]))["exceptions"] if "PyPI:torch@" in e["motivo"]]
print(malas); sys.exit(1 if malas else 0)' "$1"
}

@test "la fuente fija torch >= 2.11.0 en las dos plataformas" {
  run torch_floor "$SRC"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "el lock resuelve torch >= 2.11.0 en las dos plataformas" {
  run torch_floor "$LOCK"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "la línea base ya no exceptúa avisos de torch" {
  run sin_excepcion_torch "$BASE"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "caso negativo: un torch 2.8.0 en una sola plataforma no pasa el mínimo" {
  printf 'torch==2.11.0 ; sys_platform == "darwin"\ntorch==2.8.0+cpu ; sys_platform != "darwin"\n' \
    > "$BATS_TEST_TMPDIR/lock.txt"
  run torch_floor "$BATS_TEST_TMPDIR/lock.txt"
  [ "$status" -eq 1 ]
}

@test "caso negativo: un fichero sin pins de torch no pasa el mínimo" {
  : > "$BATS_TEST_TMPDIR/vacio.txt"
  run torch_floor "$BATS_TEST_TMPDIR/vacio.txt"
  [ "$status" -eq 1 ]
}

@test "caso negativo: una excepción de torch en la línea base se detecta" {
  printf '{"exceptions":[{"id":"X","motivo":"pendiente de subida: PyPI:torch@2.8.0"}]}' \
    > "$BATS_TEST_TMPDIR/base.json"
  run sin_excepcion_torch "$BATS_TEST_TMPDIR/base.json"
  [ "$status" -eq 1 ]
}
