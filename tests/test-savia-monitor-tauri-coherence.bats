#!/usr/bin/env bats
# SE-466: el Cargo.lock de savia-monitor fija una familia tauri coherente.
# tauri 2.11.x declara sus crates hermanos con «^» (tauri-runtime ^2.11.1…), así
# que cargo puede emparejarlo con tauri-runtime 2.12, que cambia la API, y el
# crate tauri deja de compilar (E0277 window::Monitor, E0599 UnexpectedMenuKind).
# Desde 2.12.0 upstream los fija con «~», y en todas las líneas publicadas
# (2.10 a 2.13) tauri-runtime y tauri-runtime-wry comparten major.minor con tauri.
# MONITOR_CARGO_LOCK permite pasar el test sobre otro lock.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
LOCK="${MONITOR_CARGO_LOCK:-$ROOT/projects/savia-monitor/src-tauri/Cargo.lock}"

# Imprime la única versión de $1 en el lock; falla si falta o hay varias.
only_version() {
  python3 -I - "$LOCK" "$1" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as fh:
    data = tomllib.load(fh)
vs = [p["version"] for p in data.get("package", []) if p["name"] == sys.argv[2]]
if len(vs) != 1:
    print(f"{sys.argv[2]}: {len(vs)} versiones en el lock {vs}")
    sys.exit(1)
print(vs[0])
PY
}

minor_of() { echo "$1" | cut -d. -f1,2; }

same_line_as_tauri() {
  local t r
  t="$(only_version tauri)" || { echo "$t"; return 1; }
  r="$(only_version "$1")" || { echo "$r"; return 1; }
  [ "$(minor_of "$t")" = "$(minor_of "$r")" ] || { echo "tauri $t con $1 $r"; return 1; }
}

@test "tauri-runtime es de la misma línea que tauri" {
  run same_line_as_tauri tauri-runtime
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "tauri-runtime-wry es de la misma línea que tauri" {
  run same_line_as_tauri tauri-runtime-wry
  echo "$output"
  [ "$status" -eq 0 ]
}
