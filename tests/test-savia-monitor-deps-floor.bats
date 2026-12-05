#!/usr/bin/env bats
# SE-466 «Actualizar primero»: el Cargo.lock de savia-monitor no fija ninguna
# versión por debajo de la mínima que corrige sus avisos altos o sin severidad
# de OSV (consulta del 2026-11-28). Cargo admite varias versiones de un mismo
# crate: todas deben estar en o por encima del suelo.
# Límite: los suelos son una foto de esa fecha escrita a mano. Detectan que el
# lock vuelva atrás, no avisos nuevos; esos los caza el gate OSV de SE-466.
# MONITOR_CARGO_LOCK permite pasar el test sobre otro lock (p. ej. el de main).
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
LOCK="${MONITOR_CARGO_LOCK:-$ROOT/projects/savia-monitor/src-tauri/Cargo.lock}"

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

# Sale 0 si la versión $1 >= $2, con precedencia SemVer 2.0 (§11): el build (+...)
# se ignora y un pre-release (-rc.1) es menor que su versión estable.
version_ge() {
  python3 -I - "$1" "$2" <<'PY'
import sys
def key(v):
    core, _, pre = v.split("+")[0].partition("-")
    nums = [int(x) for x in core.split(".")]
    if not pre:
        return (nums, 1, [])  # estable > cualquier pre-release del mismo núcleo
    # identificador numérico < alfanumérico; numéricos por valor, el resto en ASCII
    ids = [(0, int(x), "") if x.isdigit() else (1, 0, x) for x in pre.split(".")]
    return (nums, 0, ids)
sys.exit(0 if key(sys.argv[1]) >= key(sys.argv[2]) else 1)
PY
}

check_floor() {
  local name="$1" floor="$2" versions v
  versions="$(lock_versions | awk -v n="$name" '$1 == n { print $2 }')"
  [ -n "$versions" ] || { echo "$name no está en el lock"; return 1; }
  for v in $versions; do
    version_ge "$v" "$floor" || { echo "$name $v < $floor"; return 1; }
  done
}

@test "el lock existe y es TOML válido" {
  [ -f "$LOCK" ]
  run lock_versions
  [ "$status" -eq 0 ]
  [ -n "$output" ]
}

@test "tauri >= 2.11.1 (GHSA-7gmj-67g7-phm9)" { run check_floor tauri 2.11.1; echo "$output"; [ "$status" -eq 0 ]; }
@test "openssl >= 0.10.80 (5 altos y los de 0.10.79)" { run check_floor openssl 0.10.80; echo "$output"; [ "$status" -eq 0 ]; }
@test "rustls-webpki >= 0.103.16 (GHSA-82j2, CVE-2026-111943, RUSTSEC-2026-0382)" { run check_floor rustls-webpki 0.103.16; echo "$output"; [ "$status" -eq 0 ]; }
@test "url >= 2.5.9 (GHSA-hrj5-67jp-wqp9)" { run check_floor url 2.5.9; echo "$output"; [ "$status" -eq 0 ]; }
@test "quick-xml >= 0.41.0 (RUSTSEC-2026-0194/0195)" { run check_floor quick-xml 0.41.0; echo "$output"; [ "$status" -eq 0 ]; }
@test "tokio >= 1.51.6 (RUSTSEC-2026-0386)" { run check_floor tokio 1.51.6; echo "$output"; [ "$status" -eq 0 ]; }
@test "h2 >= 0.4.16 (GHSA-q83h, RUSTSEC-2026-0258)" { run check_floor h2 0.4.16; echo "$output"; [ "$status" -eq 0 ]; }
@test "rustix >= 1.1.6 (GHSA-jh2m, RUSTSEC-2026-0486)" { run check_floor rustix 1.1.6; echo "$output"; [ "$status" -eq 0 ]; }
@test "anyhow >= 1.0.103 (RUSTSEC-2026-0190)" { run check_floor anyhow 1.0.103; echo "$output"; [ "$status" -eq 0 ]; }
@test "event-listener >= 5.4.2 (RUSTSEC-2026-0221)" { run check_floor event-listener 5.4.2; echo "$output"; [ "$status" -eq 0 ]; }

@test "SemVer: un pre-release por debajo del suelo estable no lo cumple (0.10.80-rc.1 < 0.10.80)" {
  run version_ge 0.10.80-rc.1 0.10.80
  [ "$status" -ne 0 ]
}
@test "SemVer: pre-release del suelo cumple solo si es igual o posterior (rc.2 >= rc.1; rc.1 < rc.2)" {
  run version_ge 1.0.0-rc.2 1.0.0-rc.1
  [ "$status" -eq 0 ]
  run version_ge 1.0.0-rc.1 1.0.0-rc.2
  [ "$status" -ne 0 ]
  run version_ge 1.0.0-alpha.9 1.0.0-alpha.10
  [ "$status" -ne 0 ]
}
@test "SemVer: la estable cumple el suelo pre-release; los metadatos de build no cuentan" {
  run version_ge 1.0.0 1.0.0-rc.1
  [ "$status" -eq 0 ]
  run version_ge 1.0.0+build.5 1.0.0
  [ "$status" -eq 0 ]
  run version_ge 0.10.81 0.10.80
  [ "$status" -eq 0 ]
}
@test "SemVer: un lock con openssl 0.10.80-rc.1 no pasa el suelo 0.10.80" {
  d="$(mktemp -d)"
  printf '[[package]]\nname = "openssl"\nversion = "0.10.80-rc.1"\n' > "$d/Cargo.lock"
  LOCK="$d/Cargo.lock" run check_floor openssl 0.10.80
  rm -rf "$d"
  [ "$status" -ne 0 ]
}

@test "sin crates unic-* sin mantenimiento (RUSTSEC-2025-0075/0080/0081/0098/0100)" {
  run lock_versions
  [ "$status" -eq 0 ]
  unic="$(printf '%s\n' "$output" | awk '$1 ~ /^unic-/')"
  echo "$unic"
  [ -z "$unic" ]
}
