#!/usr/bin/env bats
# SE-442 c: el lock de memoria no resuelve un filelock con avisos de OSV.
# 4.3.0 es la primera versión sin avisos. Test estático, sin red.
# Ref: docs/specs/SE-442-repo-security-posture.spec.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LOCK="$ROOT/scripts/requirements-memory.lock.txt"
  INSTALL="$ROOT/scripts/install-memory-deps.sh"
  TMP="$BATS_TEST_TMPDIR"
}

# Sale 0 solo si $1 tiene pins de filelock y todos son versiones finales >= 4.3.0.
# Un prerelease (4.3.0rc1) es anterior a 4.3.0; lo que no se entiende no pasa.
filelock_floor() {
  python3 -I - "$1" <<'PY'
import re, sys
pins = re.findall(r"^filelock[ \t]*==[ \t]*([^\s;\\]+)", open(sys.argv[1]).read(), re.M | re.I)
def ok(v):
    if not re.fullmatch(r"[0-9]+(\.[0-9]+)*(\.post[0-9]+)?", v):
        return False
    nums = [int(x) for x in v.split(".post")[0].split(".")]
    return tuple(nums + [0, 0])[:3] >= (4, 3, 0)
bad = [v for v in pins if not ok(v)]
print("pins:", len(pins), "bajo el mínimo:", bad)
sys.exit(1 if not pins or bad else 0)
PY
}

# Ejecuta el mínimo sobre un lock con las líneas dadas.
floor_of() {
  printf '%s\n' "$@" > "$TMP/lock.txt"
  run filelock_floor "$TMP/lock.txt"
}

@test "el lock de memoria resuelve filelock >= 4.3.0" {
  run filelock_floor "$LOCK"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "caso negativo: filelock 4.2.4 no pasa el mínimo" {
  floor_of 'filelock==4.2.4'
  [ "$status" -eq 1 ]
  [[ "$output" == *"4.2.4"* ]]
}

@test "caso negativo: un fichero sin pins de filelock (empty) no pasa el mínimo" {
  : > "$TMP/vacio.txt"
  run filelock_floor "$TMP/vacio.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"pins: 0"* ]]
}

@test "caso negativo: un lock nonexistent no pasa el mínimo" {
  run filelock_floor "$TMP/no-existe.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *"No such file"* ]]
}

@test "boundary: 4.2.99 no pasa y 4.3.0 sí" {
  floor_of 'filelock==4.2.99'
  [ "$status" -eq 1 ]
  floor_of 'filelock==4.3.0'
  [ "$status" -eq 0 ]
}

@test "boundary: la comparación es numérica, 4.10.0 y 10.0 pasan" {
  floor_of 'filelock==4.10.0 ; python_version >= "3.12"'
  [ "$status" -eq 0 ]
  floor_of 'filelock==10.0'
  [ "$status" -eq 0 ]
}

@test "caso negativo: con varios pins basta uno bajo para fallar" {
  floor_of 'filelock==4.7.0 ; sys_platform == "linux"' 'filelock==4.2.0 ; sys_platform == "win32"'
  [ "$status" -eq 1 ]
  [[ "$output" == *"pins: 2"* && "$output" == *"4.2.0"* && "$output" != *"'4.7.0'"* ]]
}

@test "caso negativo: un prerelease de 4.3.0 es inferior a 4.3.0 (invalid)" {
  local v
  for v in 4.3.0rc1 4.3.0b2 4.3.0a1 4.3.0.dev0; do
    floor_of "filelock==$v \\"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$v"* ]]
  done
}

@test "caso negativo: un pin incompleto o con otra mayúscula no se escapa" {
  floor_of 'filelock==4.7.0' 'filelock==4.2'
  [ "$status" -eq 1 ]
  floor_of 'filelock==4.7.0' 'FileLock==3.0.0'
  [ "$status" -eq 1 ]
}

@test "caso negativo: un rango sin pin exacto no cuenta como pin" {
  floor_of 'filelock>=4.3.0'
  [ "$status" -eq 1 ]
}

@test "seguridad: el pin de filelock lleva hashes sha256" {
  run python3 -I - "$LOCK" <<'PY'
import re, sys
blocks = re.findall(r"^filelock==.*(?:\n[ \t]+.*)*", open(sys.argv[1]).read(), re.M)
assert blocks, "sin bloque filelock"
for b in blocks:
    assert re.search(r"--hash=sha256:[0-9a-f]{64}(?![0-9a-f])", b), b
print("bloques:", len(blocks))
PY
  [ "$status" -eq 0 ]
  [[ "$output" == *"bloques: "* ]]
}

@test "seguridad: el instalador usa set -euo pipefail y exige hashes del lock" {
  grep -q '^set -euo pipefail' "$INSTALL"
  grep -q -- '--require-hashes' "$INSTALL"
  grep -q 'requirements-memory.lock.txt' "$INSTALL"
}

@test "error: sin Python el instalador falla y no crea el venv" {
  run env SAVIA_SYSTEM_PYTHON="$TMP/no-python" SAVIA_VENV_DIR="$TMP/venv" bash "$INSTALL"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Python 3 not found"* ]]
  [ ! -e "$TMP/venv" ]
}
