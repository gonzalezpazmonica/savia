#!/usr/bin/env bats
# SE-466 «Actualizar primero»: el uv.lock de Savia Sonora no fija ninguna versión
# por debajo de la mínima que corrige sus avisos altos y críticos de OSV
# (consulta del 2026-11-28). Cada paquete aparece una sola vez: un lock bifurcado
# por versión de Python dejaría la rama vieja con la versión vulnerable.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
APP="$ROOT/projects/savia-sonora/app"
LOCK="$APP/uv.lock"

# Imprime «nombre versión» de cada [[package]] del lock.
lock_versions() {
  python3 -I - "$LOCK" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as fh:
    data = tomllib.load(fh)
for pkg in data.get("package", []):
    print(pkg["name"], pkg["version"])
PY
}

# Sale 0 si la versión $1 >= $2 (comparación numérica por componentes).
version_ge() {
  python3 -I - "$1" "$2" <<'PY'
import sys
def key(v):
    return [int(x) for x in v.split("+")[0].split(".")]
sys.exit(0 if key(sys.argv[1]) >= key(sys.argv[2]) else 1)
PY
}

check_floor() {
  local name="$1" floor="$2" versions
  versions="$(lock_versions | awk -v n="$name" '$1 == n { print $2 }')"
  [ -n "$versions" ] || { echo "$name no está en el lock"; return 1; }
  [ "$(printf '%s\n' "$versions" | wc -l)" -eq 1 ] || { echo "$name bifurcado: $versions"; return 1; }
  version_ge "$versions" "$floor" || { echo "$name $versions < $floor"; return 1; }
}

@test "el lock existe y es TOML válido" {
  [ -f "$LOCK" ]
  run lock_versions
  [ "$status" -eq 0 ]
  [ -n "$output" ]
}

@test "pillow >= 13.0.0 (críticos y altos)" { run check_floor pillow 13.0.0; echo "$output"; [ "$status" -eq 0 ]; }
@test "aiohttp >= 3.14.4 (altos)" { run check_floor aiohttp 3.14.4; echo "$output"; [ "$status" -eq 0 ]; }
@test "anyio >= 4.14.2 (crítico)" { run check_floor anyio 4.14.2; echo "$output"; [ "$status" -eq 0 ]; }
@test "certifi >= 2026.10.18 (crítico)" { run check_floor certifi 2026.10.18; echo "$output"; [ "$status" -eq 0 ]; }
@test "cryptography >= 50.0.0 (altos)" { run check_floor cryptography 50.0.0; echo "$output"; [ "$status" -eq 0 ]; }
@test "filelock >= 4.2.1 (alto)" { run check_floor filelock 4.2.1; echo "$output"; [ "$status" -eq 0 ]; }
@test "fsspec >= 2026.6.0 (alto)" { run check_floor fsspec 2026.6.0; echo "$output"; [ "$status" -eq 0 ]; }

@test "requires-python >= 3.11: pillow 13 y filelock 4.2.1 no admiten 3.10 (fin de vida 2026-10)" {
  run grep -E '^requires-python = ">=3\.1[1-9]"' "$APP/pyproject.toml"
  [ "$status" -eq 0 ]
  run python3 -I -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[1],"rb")); print(d["requires-python"])' "$LOCK"
  [[ "$output" == ">=3.11"* ]]
}
