#!/usr/bin/env bats
# SE-466: desde tauri 2.11 / tao 0.37 el lock de savia-monitor trae
# libdbus-sys (feature por defecto tauri/dbus → tao/dbus → dbus), que enlaza
# con la libdbus-1 del sistema por pkg-config. Si el lock la trae, el README
# debe pedir la cabecera de desarrollo para construir y los paquetes .deb/.rpm
# deben depender de la librería en tiempo de ejecución.
# Ref: docs/specs/SE-466-dependency-vulnerability-triage.spec.md

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
MON="${MONITOR_DIR:-$ROOT/projects/savia-monitor}"
LOCK="$MON/src-tauri/Cargo.lock"
README="$MON/README.md"
CONF="$MON/src-tauri/tauri.conf.json"

lock_has_libdbus() {
  python3 -I - "$LOCK" <<'PY'
import sys, tomllib
with open(sys.argv[1], "rb") as fh:
    data = tomllib.load(fh)
sys.exit(0 if any(p["name"] == "libdbus-sys" for p in data.get("package", [])) else 1)
PY
}

# Imprime la orden de instalación (con continuaciones) que empieza por $2.
install_cmd() {
  python3 -I - "$1" "$2" <<'PY'
import sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
out, on = [], False
for line in lines:
    if not on and line.strip().startswith(sys.argv[2]):
        on = True
    if on:
        out.append(line)
        if not line.rstrip().endswith("\\"):
            break
print(" ".join(out))
PY
}

# Imprime los depends del paquete $2 (deb|rpm) de tauri.conf.json.
bundle_depends() {
  python3 -I - "$1" "$2" <<'PY'
import sys, json
conf = json.load(open(sys.argv[1], encoding="utf-8"))
print(" ".join(conf["bundle"]["linux"][sys.argv[2]]["depends"]))
PY
}

# Fail-closed a propósito. Si una subida quita libdbus-sys del lock (por ejemplo,
# desactivando la feature `dbus` de tauri/tao), este test se pone rojo. En ese caso
# no hay que relajarlo: se retira la suite entera, junto con libdbus-1-dev/dbus-devel
# del README y libdbus-1-3/dbus-libs de los `depends` de tauri.conf.json.
@test "el lock trae libdbus-sys (precondición de esta suite)" {
  run lock_has_libdbus
  [ "$status" -eq 0 ]
}

@test "README: apt install pide libdbus-1-dev" {
  run install_cmd "$README" "sudo apt install"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ " $output " == *" libdbus-1-dev "* ]]
}

@test "README: dnf install pide dbus-devel" {
  run install_cmd "$README" "sudo dnf install"
  echo "$output"
  [ "$status" -eq 0 ]
  [[ " $output " == *" dbus-devel "* ]]
}

@test "tauri.conf.json: el .deb depende de libdbus-1-3" {
  run bundle_depends "$CONF" deb
  echo "$output"
  [ "$status" -eq 0 ]
  [[ " $output " == *" libdbus-1-3 "* ]]
}

@test "tauri.conf.json: el .rpm depende de dbus-libs" {
  run bundle_depends "$CONF" rpm
  echo "$output"
  [ "$status" -eq 0 ]
  [[ " $output " == *" dbus-libs "* ]]
}
