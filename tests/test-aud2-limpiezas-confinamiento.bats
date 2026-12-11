#!/usr/bin/env bats
# Auditoria externa Codex (limpiezas, 2026-12-11): los scripts de borrado/reescritura
# deben fallar cerrado ante stat roto, ids con "..", symlinks y rutas externas.
# Todo en arboles temporales; nada toca el repo real.

REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"

setup() {
  T="$BATS_TEST_TMPDIR/w"
  mkdir -p "$T"
}

# --- P1.1 output-cleanup: stat roto no puede clasificar como antiguo ---

@test "output-cleanup: stat que falla aborta sin borrar (--execute)" {
  mkdir -p "$T/scripts" "$T/output" "$T/shim"
  cp "$REPO_ROOT/scripts/output-cleanup.sh" "$T/scripts/"
  touch "$T/output/reciente.md"
  printf '#!/bin/sh\nexit 1\n' > "$T/shim/stat"; chmod +x "$T/shim/stat"
  run bash -c "echo y | PATH='$T/shim':\$PATH bash '$T/scripts/output-cleanup.sh' --execute"
  [ "$status" -ne 0 ]
  [ -f "$T/output/reciente.md" ]
}

# --- P1.2 loop-state-prune: --skill no escapa de output/loop-state ---

@test "loop-state-prune: --skill con .. se rechaza y no reescribe fuera" {
  mkdir -p "$T/scripts" "$T/output/loop-state" "$T/fuera"
  cp "$REPO_ROOT/scripts/loop-state-prune.sh" "$T/scripts/"
  printf -- '- [ ] item\n' > "$T/fuera/STATE.md"
  before="$(cat "$T/fuera/STATE.md")"
  run bash "$T/scripts/loop-state-prune.sh" --skill ../../fuera
  [ "$status" -ne 0 ]
  [ "$(cat "$T/fuera/STATE.md")" = "$before" ]
}

@test "loop-state-prune: skill que es symlink se rechaza" {
  mkdir -p "$T/scripts" "$T/output/loop-state" "$T/fuera"
  cp "$REPO_ROOT/scripts/loop-state-prune.sh" "$T/scripts/"
  printf -- '- [ ] item\n' > "$T/fuera/STATE.md"
  ln -s "$T/fuera" "$T/output/loop-state/enlace"
  run bash "$T/scripts/loop-state-prune.sh" --skill enlace
  [ "$status" -ne 0 ]
  [ "$(cat "$T/fuera/STATE.md")" = "- [ ] item" ]
}

# --- P1.3 dev-session-discard ---

@test "dev-session-discard: id con .. se rechaza y no borra el lock externo" {
  mkdir -p "$T/.claude/sessions" "$T/output/dev-sessions"
  : > "$T/hermano.lock"
  run env CLAUDE_PROJECT_DIR="$T/.claude/.." bash "$REPO_ROOT/scripts/dev-session-discard.sh" "../../hermano"
  [ "$status" -ne 0 ]
  [ -f "$T/hermano.lock" ]
}

@test "dev-session-discard: id con barra se rechaza" {
  mkdir -p "$T/.claude/sessions" "$T/output/dev-sessions"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO_ROOT/scripts/dev-session-discard.sh" "a/b"
  [ "$status" -ne 0 ]
}

@test "dev-session-discard: lock que es symlink se rechaza" {
  mkdir -p "$T/.claude/sessions" "$T/output/dev-sessions"
  : > "$T/objetivo"
  ln -s "$T/objetivo" "$T/.claude/sessions/s1.lock"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1
  [ "$status" -ne 0 ]
  [ -f "$T/objetivo" ]
}

# --- P1.4 memory-prune ---

@test "memory-prune --apply: store symlink se rechaza sin tocar el destino" {
  mkdir -p "$T/output"
  printf '{"id":"a","confidence":0.1,"created":"2000-01-01T00:00:00Z"}\n' > "$T/externo.jsonl"
  ln -s "$T/externo.jsonl" "$T/output/.memory-store.jsonl"
  before="$(cat "$T/externo.jsonl")"
  run env PROJECT_ROOT="$T" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --confidence-threshold 1 --age-days 0
  [ "$status" -ne 0 ]
  [ "$(cat "$T/externo.jsonl")" = "$before" ]
}

@test "memory-prune --apply: --store fuera del workspace se rechaza" {
  mkdir -p "$T/output" "$T/ws"
  printf '{"id":"a"}\n' > "$T/fuera.jsonl"
  run env PROJECT_ROOT="$T/ws" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --store "$T/fuera.jsonl"
  [ "$status" -ne 0 ]
  [ "$(cat "$T/fuera.jsonl")" = '{"id":"a"}' ]
}

# --- P2.2 session-cleanup ---

@test "session-cleanup cleanup: SAVIA_PIDS_FILE externo con otro nombre no se borra" {
  : > "$T/importante.txt"
  run env SAVIA_PIDS_FILE="$T/importante.txt" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ -f "$T/importante.txt" ]
}

@test "session-cleanup cleanup: symlink como fichero de pids no se sigue" {
  : > "$T/objetivo"
  ln -s "$T/objetivo" "$T/.session-pids-x.json"
  run env SAVIA_PIDS_FILE="$T/.session-pids-x.json" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ -f "$T/objetivo" ]
}

# --- P2.4 loop-state-prune: la poda se ejercita de verdad ---

mk_state() {
  mkdir -p "$T/scripts" "$T/output/loop-state/sk"
  cp "$REPO_ROOT/scripts/loop-state-prune.sh" "$T/scripts/"
  # agent/rama-inexistente no existe ni local ni remota (T no es repo) -> se resuelve.
  cat > "$T/output/loop-state/sk/STATE.md" <<'S'
# Loop State — sk

## High Priority (loop actuando o esperando humano)

- [ ] agent/rama-inexistente — hecha

## Watch List

- [ ] sin-identificador sigue viva

## Recently Resolved

- [x] vieja-1
- [x] vieja-2
- [x] vieja-3

## Noise / Ignored

S
}

@test "loop-state-prune: --max-resolved 2 mueve el resuelto y recorta con items reales" {
  mk_state
  run bash "$T/scripts/loop-state-prune.sh" --skill sk --max-resolved 2
  [ "$status" -eq 0 ]
  f="$T/output/loop-state/sk/STATE.md"
  [ "$(grep -c '^- \[x\]' "$f")" -eq 2 ]
  grep -q 'x\] agent/rama-inexistente' "$f"
  ! grep -q 'vieja-2' "$f"
  # caso negativo: el item sin identificador no se mueve
  grep -q '^- \[ \] sin-identificador' "$f"
}

@test "loop-state-prune: --max-resolved 0 vacia Recently Resolved y conserva los vivos" {
  mk_state
  run bash "$T/scripts/loop-state-prune.sh" --skill sk --max-resolved 0
  [ "$status" -eq 0 ]
  f="$T/output/loop-state/sk/STATE.md"
  [ "$(grep -c '^- \[x\]' "$f")" -eq 0 ]
  grep -q '^- \[ \] sin-identificador' "$f"
}

@test "loop-state-prune: --dry-run con items reales no modifica" {
  mk_state
  before="$(cat "$T/output/loop-state/sk/STATE.md")"
  run bash "$T/scripts/loop-state-prune.sh" --skill sk --max-resolved 1 --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"newly resolved items: 1"* ]]
  [ "$(cat "$T/output/loop-state/sk/STATE.md")" = "$before" ]
}
