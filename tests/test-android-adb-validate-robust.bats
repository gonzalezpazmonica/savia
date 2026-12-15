#!/usr/bin/env bats
# android-adb-validate.sh: dd en cualquier orden de operandos, `root` solo como subcomando, y fallo
# cerrado si faltan dependencias (timeout, grep con PCRE).
# Hallazgos P1-6, P2-2 y P2-5 de la auditoría externa dome-guard-adb.

HOOK=".claude/hooks/android-adb-validate.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$(pwd)"
  export SAVIA_HOOK_PROFILE="${SAVIA_HOOK_PROFILE:-standard}"
  TEST_HOME="$(mktemp -d "${BATS_TEST_TMPDIR:-/tmp}/adbr-XXXXXX")"
}
teardown() { rm -rf "$TEST_HOME"; }

payload() { jq -cn --arg c "$1" '{tool_input:{command:$c}}'; }

run_cmd() { HOME="$TEST_HOME" run bash "$HOOK" <<< "$(payload "$1")"; }

last_log() { tail -n 1 "$TEST_HOME/.claude/logs/android-adb.log" 2>/dev/null; }

# ── P1-6 ────────────────────────────────────────────────────────────────────

@test "dd con if= antes de of= se bloquea" {
  run_cmd "adb shell dd if=/dev/zero of=/dev/null count=0"
  [ "$status" -eq 2 ]
}

@test "dd con of= antes de if= se bloquea" {
  run_cmd "adb shell dd of=/dev/null if=/dev/zero count=0"
  [ "$status" -eq 2 ]
}

@test "dd solo con of= se bloquea" {
  run_cmd "adb shell dd of=/dev/block/sda1 count=1"
  [ "$status" -eq 2 ]
}

@test "dd con if= tras otras opciones se bloquea" {
  run_cmd "adb -s emu1 shell dd bs=512 count=0 if=/dev/zero of=/dev/null"
  [ "$status" -eq 2 ]
}

@test "una palabra que contiene dd no se bloquea" {
  run_cmd "adb shell ls /sdcard/add_if=x"
  [ "$status" -eq 0 ]
}

# ── P2-5 ────────────────────────────────────────────────────────────────────

@test "adb shell echo rooted no es adb root" {
  run_cmd "adb shell echo rooted"
  [ "$status" -eq 0 ]
  [[ "$(last_log)" == *"SAFE"* ]]
}

@test "adb root sigue bloqueado" {
  run_cmd "adb root"
  [ "$status" -eq 2 ]
}

@test "adb -s serie root sigue bloqueado" {
  run_cmd "adb -s emu1 root"
  [ "$status" -eq 2 ]
}

@test "adb root encadenado tras otra orden sigue bloqueado" {
  run_cmd "adb devices && adb root"
  [ "$status" -eq 2 ]
}

@test "adb wait-for-device root sigue bloqueado: el cliente encadena la orden tras wait-for" {
  run_cmd "adb wait-for-device root"
  [ "$status" -eq 2 ]
}

@test "adb con serie y wait-for-usb antes de root sigue bloqueado" {
  run_cmd "adb -s emu1 wait-for-usb root"
  [ "$status" -eq 2 ]
}

@test "adb -s con argumento entre comillas con espacios antes de root sigue bloqueado" {
  run_cmd 'adb -s "a b" root'
  [ "$status" -eq 2 ]
}

@test "adb shell echo root no es adb root" {
  run_cmd "adb shell echo root"
  [ "$status" -eq 0 ]
}

# ── P2-2 ────────────────────────────────────────────────────────────────────

# Directorio de PATH con todo /usr/bin y /bin salvo lo que se excluya.
farm() {  # farm <dir> <excluir...>
  local d="$1"; shift
  mkdir -p "$d"
  local f b
  for f in /usr/bin/* /bin/*; do
    b="$(basename "$f")"
    [[ -e "$d/$b" ]] && continue
    ln -s "$f" "$d/$b" 2>/dev/null || true
  done
  for b in "$@"; do rm -f "$d/$b"; done
}

@test "sin timeout la orden bloqueada se sigue evaluando" {
  farm "$TEST_HOME/bin" timeout
  PATH="$TEST_HOME/bin" HOME="$TEST_HOME" run bash "$HOOK" <<< "$(payload 'adb shell rm -rf /sdcard')"
  [ "$status" -eq 2 ]
}

@test "grep sin PCRE falla cerrado en una orden bloqueable" {
  farm "$TEST_HOME/bin" grep
  cat > "$TEST_HOME/bin/grep" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
  case "$a" in -*P*) echo "grep: Perl matching not supported in a --disable-perl-regexp build" >&2; exit 2 ;; esac
done
exec /usr/bin/grep "$@"
EOF
  chmod +x "$TEST_HOME/bin/grep"
  PATH="$TEST_HOME/bin" HOME="$TEST_HOME" run bash "$HOOK" <<< "$(payload 'adb shell rm -rf /sdcard')"
  [ "$status" -eq 2 ]
  [[ "$output" == *"grep"* ]]
  [[ "$(last_log)" != *"SAFE"* ]]
}

@test "un código de salida 2 de grep solo en los patrones PCRE bloqueables falla cerrado" {
  farm "$TEST_HOME/bin" grep
  cat > "$TEST_HOME/bin/grep" <<'EOF'
#!/usr/bin/env bash
# Falla solo la evaluación PCRE de un patrón real (lookbehind); la sonda 'x' y el prefiltro -E funcionan.
case " $* " in *" -qP "*"(?<"*) echo "grep: exceeded PCRE's backtracking limit" >&2; exit 2 ;; esac
exec /usr/bin/grep "$@"
EOF
  chmod +x "$TEST_HOME/bin/grep"
  PATH="$TEST_HOME/bin" HOME="$TEST_HOME" run bash "$HOOK" <<< "$(payload 'adb shell ls /sdcard')"
  [ "$status" -eq 2 ]
  [[ "$(last_log)" != *"SAFE"* ]]
}

@test "un código de salida 2 de grep en cualquier patrón falla cerrado" {
  farm "$TEST_HOME/bin" grep
  # La sonda global (patrón 'x') funciona; los patrones reales con lookbehind fallan en ejecución.
  cat > "$TEST_HOME/bin/grep" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do
  case "$a" in *adb*) echo "grep: exceeded PCRE's backtracking limit" >&2; exit 2 ;; esac
done
exec /usr/bin/grep "$@"
EOF
  chmod +x "$TEST_HOME/bin/grep"
  PATH="$TEST_HOME/bin" HOME="$TEST_HOME" run bash "$HOOK" <<< "$(payload 'adb shell ls /sdcard')"
  [ "$status" -eq 2 ]
  [[ "$(last_log)" != *"SAFE"* ]]
}
