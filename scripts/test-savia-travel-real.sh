#!/bin/bash
# test-savia-travel-real.sh — Tests que invocan el script REAL savia-travel.sh
# (y savia-travel-init.sh) con HOME y temporales aislados. A diferencia de
# test-savia-travel.sh, no reimplementan tar/openssl.
# Uso: bash scripts/test-savia-travel-real.sh

set -uo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; NC='\033[0m'
PASS=0; FAIL=0
SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
REAL_OPENSSL="$(command -v openssl)"
PHRASE="frase-secreta-de-prueba-2026"

BASE=$(mktemp -d)
source "$SCRIPTS_DIR/lib/path-contain.sh"
trap 'safe_rm_rf "$(dirname "$BASE")" "$BASE"' EXIT

ok()   { PASS=$((PASS + 1)); echo -e "${GREEN}✅ $1${NC}"; }
bad()  { FAIL=$((FAIL + 1)); echo -e "${RED}❌ $1${NC}"; }
check() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }
not() { ! "$@"; }
empty_dir() { [ -z "$(ls -A "$1")" ]; }
same_hash() { [ "$(cat "$1")" = "$(sha256sum "$2" | cut -d' ' -f1)" ]; }

# Raíz falsa: el script calcula ROOT_DIR como el padre de su carpeta, así que
# una copia en $ROOT/scripts empaqueta solo $ROOT (no el repo real).
ROOT="$BASE/root"; HOME_DIR="$BASE/home"; USB="$BASE/usb"; TMPD="$BASE/tmp"
SHIM="$BASE/shim"; LOG="$BASE/openssl-argv.log"
mkdir -p "$ROOT/scripts" "$ROOT/docs" "$HOME_DIR" "$USB" "$TMPD" "$SHIM"
cp "$SCRIPTS_DIR"/savia-travel.sh "$SCRIPTS_DIR"/savia-travel-ops.sh \
   "$SCRIPTS_DIR"/savia-travel-init.sh "$ROOT/scripts/"
echo "# CLAUDE.md prueba" > "$ROOT/CLAUDE.md"
echo "contenido" > "$ROOT/docs/a.md"
TRAVEL="$ROOT/scripts/savia-travel.sh"

# Shim de openssl: registra argv y el modo/ruta del fichero de entrada.
cat > "$SHIM/openssl" <<EOF
#!/bin/bash
echo "ARGV: \$*" >> "$LOG"
prev=""
for a in "\$@"; do
  if [ "\$prev" = "-in" ] && [ -f "\$a" ]; then
    echo "IN: \$a MODE: \$(stat -c %a "\$a")" >> "$LOG"
  fi
  prev="\$a"
done
exec "$REAL_OPENSSL" "\$@"
EOF
chmod +x "$SHIM/openssl"

run_travel() {  # run_travel <args...> ; entorno aislado, shim primero en PATH
  HOME="$HOME_DIR" TMPDIR="$TMPD" PATH="$SHIM:$PATH" bash "$TRAVEL" "$@"
}

echo "━━━ Test: savia-travel.sh real ━━━"

# ── Pack (hallazgo 1 y 2) ───────────────────────────────────────────
: > "$LOG"
run_travel pack "$USB" "$PHRASE" >"$BASE/pack.out" 2>&1; RC=$?
check "pack real termina con 0" [ $RC -eq 0 ]
check "pack crea savia-backup.enc" [ -s "$USB/savia-backup.enc" ]
check "pack crea savia-backup.manifest" [ -s "$USB/savia-backup.manifest" ]
check "la passphrase no aparece en argv de openssl" not grep -q "$PHRASE" "$LOG"
check "argv no usa pass:<texto>" not grep -q -- "pass:" "$LOG"
check "temporal de tar no es /tmp/savia.tar.gz" not grep -q "IN: /tmp/savia.tar.gz" "$LOG"
check "temporal de tar con modo 600" grep -E "^IN: .*savia.* MODE: 600$" "$LOG"
check "el temporal se limpia tras pack" empty_dir "$TMPD"
check "el manifiesto es sha256 del archivo cifrado" same_hash "$USB/savia-backup.manifest" "$USB/savia-backup.enc"

# tar falla -> pack aborta (antes: '|| true' seguía adelante)
FAILTAR="$BASE/failtar"; mkdir -p "$FAILTAR" "$BASE/usb2"
printf '#!/bin/bash\nprintf parcial > "$2"\nexit 2\n' > "$FAILTAR/tar"; chmod +x "$FAILTAR/tar"
HOME="$HOME_DIR" TMPDIR="$TMPD" PATH="$FAILTAR:$PATH" bash "$TRAVEL" pack "$BASE/usb2" "$PHRASE" >/dev/null 2>&1; RC=$?
check "pack aborta si tar falla" [ $RC -ne 0 ]
check "pack no deja .enc si tar falla" [ ! -e "$BASE/usb2/savia-backup.enc" ]
check "no queda temporal tras fallo de tar" empty_dir "$TMPD"

# ── Verify (hallazgo 3) ─────────────────────────────────────────────
EMPTY="$BASE/empty"; mkdir -p "$EMPTY"
run_travel verify "$EMPTY" >"$BASE/v1.out" 2>&1; RC=$?
check "verify de directorio vacío falla" [ $RC -ne 0 ]
check "verify vacío no dice Verification complete" not grep -q "Verification complete" "$BASE/v1.out"

NOMAN="$BASE/noman"; mkdir -p "$NOMAN"; cp "$USB/savia-backup.enc" "$NOMAN/"
run_travel verify "$NOMAN" >/dev/null 2>&1; RC=$?
check "verify sin manifiesto falla" [ $RC -ne 0 ]

NOENC="$BASE/noenc"; mkdir -p "$NOENC"; cp "$USB/savia-backup.manifest" "$NOENC/"
run_travel verify "$NOENC" >/dev/null 2>&1; RC=$?
check "verify sin archivo falla" [ $RC -ne 0 ]

run_travel verify "$USB" >/dev/null 2>&1; RC=$?
check "verify de paquete íntegro pasa" [ $RC -eq 0 ]

TAMP="$BASE/tamper"; mkdir -p "$TAMP"; cp "$USB"/savia-backup.* "$TAMP/"
printf 'x' >> "$TAMP/savia-backup.enc"
run_travel verify "$TAMP" >/dev/null 2>&1; RC=$?
check "verify con archivo alterado falla (hash no coincide)" [ $RC -ne 0 ]

# ── Unpack (hallazgo 3: verifica antes de extraer) ─────────────────
run_travel unpack "$TAMP" "$PHRASE" >/dev/null 2>&1; RC=$?
check "unpack con archivo alterado falla" [ $RC -ne 0 ]
check "unpack alterado no extrae nada" [ ! -e "$HOME_DIR/claude" ]

run_travel unpack "$NOMAN" "$PHRASE" >/dev/null 2>&1; RC=$?
check "unpack con archivo válido pero sin manifiesto falla" [ $RC -ne 0 ]
check "unpack sin manifiesto no extrae" [ ! -e "$HOME_DIR/claude" ]

BADMAN="$BASE/badman"; mkdir -p "$BADMAN"; cp "$USB/savia-backup.enc" "$BADMAN/"
echo 0000000000000000000000000000000000000000000000000000000000000000 > "$BADMAN/savia-backup.manifest"
run_travel unpack "$BADMAN" "$PHRASE" >/dev/null 2>&1; RC=$?
check "unpack con hash de manifiesto incorrecto falla" [ $RC -ne 0 ]
check "unpack con hash incorrecto no extrae" [ ! -e "$HOME_DIR/claude" ]

run_travel unpack "$USB" "$PHRASE" >/dev/null 2>&1; RC=$?
check "unpack de paquete íntegro pasa" [ $RC -eq 0 ]
check "unpack restaura CLAUDE.md" [ -f "$HOME_DIR/claude/CLAUDE.md" ]
check "unpack restaura docs/a.md" [ -f "$HOME_DIR/claude/docs/a.md" ]
check "no queda temporal tras unpack" empty_dir "$TMPD"

# ── Dispatcher init (hallazgo 4) ────────────────────────────────────
run_travel init "$BASE/no-existe" >"$BASE/init.out" 2>&1; RC=$?
check "init llega a do_init (mensaje de uso de init)" grep -q "savia-travel.sh init <path" "$BASE/init.out"
check "init no cae en el uso general del dispatcher" not grep -q "Travel Mode Core" "$BASE/init.out"
check "init sin paquete falla con código no cero" [ $RC -ne 0 ]
check "init sin 'command not found'" not grep -q "command not found" "$BASE/init.out"

# ── Init interactivo: passphrase fuera de argv (hallazgo 2) ─────────
: > "$LOG"
printf '%s\n%s\n' "$USB" "$PHRASE" | HOME="$HOME_DIR" TMPDIR="$TMPD" PATH="$SHIM:$PATH" \
  bash "$ROOT/scripts/savia-travel-init.sh" >"$BASE/ini.out" 2>&1
check "init.sh invocó openssl" grep -q "^ARGV:" "$LOG"
check "init.sh: passphrase fuera de argv" not grep -q "$PHRASE" "$LOG"
check "init.sh: argv sin pass:<texto>" not grep -q -- "pass:" "$LOG"

echo ""
echo "━━━ Resultados: $PASS/$((PASS + FAIL)) OK, $FAIL fallos ━━━"
[ "$FAIL" -eq 0 ]
