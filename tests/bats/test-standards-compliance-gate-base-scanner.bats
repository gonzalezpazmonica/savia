#!/usr/bin/env bats
# L7 (lecciones de seguridad): un gate nunca ejecuta el código que juzga.
# SCRIPT=scripts/standards-compliance-gate.sh
#
# check_confid lanzaba "$SCRIPT_DIR/confidentiality-scan.sh --pr" del checkout de
# la PR: una PR que rebaja el escáner se juzgaba con su escáner rebajado y daba
# PASS (#1676). Ahora el escáner sale de la base (git show "$BASE:…"), igual que
# en .github/workflows/confidentiality-gate.yml, y se ejecuta con --pr-base.
# Desde la fusión con main (#1711) el arreglo es el de main: sin --base, la base es
# la base de merge con origin/main; estos casos fijan --base main.
#
# Todo ocurre en un repo git temporal: sin red, sin ~/.savia, sin el repo real.
# Ref: CHANGELOG.d/seg-fix-fusion-sin-rodeos.md

GATE_SRC="scripts/standards-compliance-gate.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/../.."
  SRC_ROOT="$PWD"
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  R="$(mktemp -d "$TMPDIR/scg-XXXXXX")/repo"
  mkdir -p "$R/scripts/lib"
  git -C "$R" init -q -b main
  git -C "$R" config user.email t@example.invalid
  git -C "$R" config user.name t
  git -C "$R" config commit.gpgsign false
  cp "$SRC_ROOT/$GATE_SRC" "$R/scripts/standards-compliance-gate.sh"
  # El gate contiene el temporal del escáner con esta librería (falla cerrado si falta).
  cp "$SRC_ROOT/scripts/lib/path-contain.sh" "$SRC_ROOT/scripts/lib/safe_rmtree.py" "$R/scripts/lib/"
}

# strict_scanner — escáner de main: admite --pr-base y declara hallazgos (exit 1).
# Deja en scanner.log los argumentos con los que se le llamó.
strict_scanner() {
  cat > "$R/scripts/confidentiality-scan.sh" <<'EOF'
#!/usr/bin/env bash
# escáner de la base (estricto)
case " $* " in *" --pr-base)"*) : ;; esac
printf 'base %s\n' "$*" >> "${SCG_LOG:?}"
for a in "$@"; do [[ "$a" == --pr-base ]] && { echo "Confidentiality scan (PR): FAIL"; exit 1; }; done
exit 1
EOF
}

lenient_scanner() {
  cat > "$R/scripts/confidentiality-scan.sh" <<'EOF'
#!/usr/bin/env bash
# escáner rebajado por la PR: todo limpio
printf 'pr %s\n' "$*" >> "${SCG_LOG:?}"
exit 0
EOF
}

commit_all() { # <mensaje>
  git -C "$R" add -A
  git -C "$R" commit -q -m "$1"
}

@test "L7: una PR que rebaja el escáner sigue juzgada por el de main (FAIL)" {
  export SCG_LOG="$R/../scanner.log"
  strict_scanner; commit_all base
  git -C "$R" checkout -q -b pr
  lenient_scanner; commit_all "rebaja el escáner"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  echo "$output"; cat "$SCG_LOG" 2>/dev/null || true
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"confid: FAIL"* ]]
  # Lo ejecutado fue el escáner de la base, con --pr-base y el commit base; nunca el de la PR.
  grep -q '^base .*--pr-base' "$SCG_LOG"
  ! grep -q '^pr ' "$SCG_LOG"
}

@test "L7: con el escáner de main limpio, la PR pasa" {
  export SCG_LOG="$R/../scanner.log"
  cat > "$R/scripts/confidentiality-scan.sh" <<'EOF'
#!/usr/bin/env bash
# escáner de la base: --pr-base) limpio
printf 'base %s\n' "$*" >> "${SCG_LOG:?}"
exit 0
EOF
  commit_all base
  git -C "$R" checkout -q -b pr
  echo cambio > "$R/README.md"; commit_all "cambio de producto"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"confid: PASS"* ]]
  grep -q -- "--pr-base $(git -C "$R" rev-parse main)" "$SCG_LOG"
  grep -q -- "--repo $R" "$SCG_LOG"
}

@test "L7: base sin escáner de confianza → FAIL (fail-closed), aunque la PR traiga uno limpio" {
  export SCG_LOG="$R/../scanner.log"
  echo x > "$R/README.md"; commit_all base
  git -C "$R" checkout -q -b pr
  lenient_scanner; commit_all "añade escáner"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  echo "$output"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"confid: FAIL"* ]]
  [[ ! -f "$SCG_LOG" ]] || ! grep -q '^pr ' "$SCG_LOG"
}

@test "L7: base inexistente → FAIL (fail-closed)" {
  export SCG_LOG="$R/../scanner.log"
  lenient_scanner; commit_all base
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base no-existe
  echo "$output"
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"confid: FAIL"* ]]
}

# El test que prohibía toda llamada a "$SCRIPT_DIR/confidentiality-scan.sh" se retiró al
# fusionar main (#1711): fuera de un repo git no hay base de la que sacar el escáner y main
# usa el del árbol de trabajo, avisándolo (tests/test-standards-gate-escaner-base.bats).

# HOLD r3 P2-1: bordes del escáner de la base (calidad SPEC-055).
@test "seguridad: el gate declara set -uo pipefail" {
  run grep -c 'set -uo pipefail' "$GATE_SRC"
  [ "$status" -eq 0 ]
  [ "$output" -ge 1 ]
}

@test "edge: escáner empty en la base → FAIL, aunque la PR traiga uno limpio" {
  export SCG_LOG="$R/../scanner.log"
  : > "$R/scripts/confidentiality-scan.sh"; commit_all base
  git -C "$R" checkout -q -b pr
  lenient_scanner; commit_all "rellena el escáner"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"confid: FAIL"* ]]
  [[ ! -f "$SCG_LOG" ]] || ! grep -q '^pr ' "$SCG_LOG"
}

@test "edge: el escáner de la base sale con rc distinto de zero (2, error) → FAIL" {
  export SCG_LOG="$R/../scanner.log"
  cat > "$R/scripts/confidentiality-scan.sh" <<'EOF'
#!/usr/bin/env bash
# escáner de la base: --pr-base) que se rompe
printf 'base %s\n' "$*" >> "${SCG_LOG:?}"
exit 2
EOF
  commit_all base
  git -C "$R" checkout -q -b pr
  echo cambio > "$R/README.md"; commit_all "cambio"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"confid: FAIL"* ]]
  grep -q '^base .*--pr-base' "$SCG_LOG"
}

@test "edge: escáner nonexistent en la base y en la PR → FAIL (fail-closed)" {
  export SCG_LOG="$R/../scanner.log"
  echo x > "$R/README.md"; commit_all base
  git -C "$R" checkout -q -b pr
  echo y > "$R/README.md"; commit_all "cambio"
  run bash "$R/scripts/standards-compliance-gate.sh" --check confid --base main
  [[ "$status" -eq 1 ]]
  [[ "$output" == *"no tiene scripts/confidentiality-scan.sh"* ]]
  [[ ! -f "$SCG_LOG" ]]
}
