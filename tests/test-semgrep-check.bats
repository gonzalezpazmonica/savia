#!/usr/bin/env bats
# Ref: docs/specs/SE-453-gate-result-contract.spec.md — Enmienda 2026-12-01 (capa Semgrep)
#
# scripts/semgrep-check.sh dice en llano si la capa Semgrep del AST Quality Gate
# puede analizar: semgrep presente y en la versión fijada. Ausente o en otra
# versión → sale 1 y da la orden de instalación con la versión exacta.
# readiness-check.sh lo usa para avisar; ast-quality-gate.sh toma de él la versión.

SCRIPT="scripts/semgrep-check.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMPDIR="$(mktemp -d)"
  mkdir -p "$TMPDIR/bin" "$TMPDIR/sys"
  for t in bash grep sed head tr cat chmod; do
    p="$(command -v "$t")" && ln -sf "$p" "$TMPDIR/sys/$t"
  done
  ORIG_PATH="$PATH"
  PATH="$TMPDIR/bin:$TMPDIR/sys"
  PIN="$(bash "$REPO_ROOT/$SCRIPT" --pinned)"
}

teardown() {
  PATH="$ORIG_PATH"; hash -r
  rm -rf "$TMPDIR"
}

fake_semgrep() { # version
  cat > "$TMPDIR/bin/semgrep" <<EOF
#!/bin/bash
[[ "\$1" == "--version" ]] && { echo "$1"; exit 0; }
exit 0
EOF
  chmod +x "$TMPDIR/bin/semgrep"
}

@test "script exists, is valid bash and uses set -uo pipefail" {
  [ -f "$REPO_ROOT/$SCRIPT" ]
  bash -n "$REPO_ROOT/$SCRIPT"
  grep -q 'set -uo pipefail' "$REPO_ROOT/$SCRIPT"
}

@test "pin: --pinned prints an exact X.Y.Z version, not a range" {
  [[ "$PIN" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

@test "missing: semgrep absent exits 1 and says the layer does not analyse" {
  run bash "$REPO_ROOT/$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no está instalado"* ]]
  [[ "$output" == *"no analiza"* ]]
}

@test "missing: the install hint carries the exact pinned version" {
  run bash "$REPO_ROOT/$SCRIPT"
  [[ "$output" == *"semgrep==$PIN"* ]]
}

@test "ok: semgrep at the pinned version exits 0" {
  fake_semgrep "$PIN"
  run bash "$REPO_ROOT/$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$PIN"* ]]
}

@test "mismatch: another version exits 1 and names both versions" {
  fake_semgrep "0.1.0"
  run bash "$REPO_ROOT/$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"0.1.0"* ]]
  [[ "$output" == *"semgrep==$PIN"* ]]
}

@test "readiness: readiness-check.sh warns through semgrep-check.sh" {
  grep -q 'semgrep-check.sh' "$REPO_ROOT/scripts/readiness-check.sh"
}

@test "docs: SKILL.md install instructions use the same pinned version and --metrics=off" {
  grep -q "semgrep==$PIN" "$REPO_ROOT/.claude/skills/ast-quality-gate/SKILL.md"
  grep -q -- '--metrics=off' "$REPO_ROOT/.claude/skills/ast-quality-gate/SKILL.md"
}
