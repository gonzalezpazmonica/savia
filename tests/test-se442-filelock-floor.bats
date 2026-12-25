#!/usr/bin/env bats
# SE-442 c: el lock de memoria no resuelve un filelock con avisos de OSV.
# 4.3.0 es la primera versión sin avisos. Test estático, sin red.
# Ref: docs/specs/SE-442-repo-security-posture.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
LOCK="$ROOT/scripts/requirements-memory.lock.txt"

# Sale 0 solo si $1 tiene pins de filelock y todos son >= 4.3.0.
filelock_floor() {
  python3 -I - "$1" <<'PY'
import re, sys
pins = re.findall(r"^filelock==([0-9]+)\.([0-9]+)\.([0-9]+)", open(sys.argv[1]).read(), re.M)
bad = [".".join(p) for p in pins if tuple(map(int, p)) < (4, 3, 0)]
print("pins:", len(pins), "bajo el mínimo:", bad)
sys.exit(1 if not pins or bad else 0)
PY
}

@test "el lock de memoria resuelve filelock >= 4.3.0" {
  run filelock_floor "$LOCK"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "caso negativo: filelock 4.2.4 no pasa el mínimo" {
  printf 'filelock==4.2.4\n' > "$BATS_TEST_TMPDIR/lock.txt"
  run filelock_floor "$BATS_TEST_TMPDIR/lock.txt"
  [ "$status" -eq 1 ]
}

@test "caso negativo: un fichero sin pins de filelock no pasa el mínimo" {
  : > "$BATS_TEST_TMPDIR/vacio.txt"
  run filelock_floor "$BATS_TEST_TMPDIR/vacio.txt"
  [ "$status" -eq 1 ]
}
