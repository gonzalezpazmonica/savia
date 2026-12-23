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

@test "dev-session-discard: id con barra se rechaza aunque exista el lock a/b" {
  mkdir -p "$T/.claude/sessions/a" "$T/output/dev-sessions"
  : > "$T/.claude/sessions/a/b.lock"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO_ROOT/scripts/dev-session-discard.sh" "a/b"
  [ "$status" -ne 0 ]
  [ -f "$T/.claude/sessions/a/b.lock" ]
}

@test "dev-session-discard: output enlazado fuera del workspace se rechaza (r1 P1)" {
  mkdir -p "$T/ws/.claude/sessions" "$T/ext/dev-sessions/s1"
  echo '{}' > "$T/ext/dev-sessions/s1/state.json"
  ln -s "$T/ext" "$T/ws/output"
  run env CLAUDE_PROJECT_DIR="$T/ws" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1 --force
  [ "$status" -ne 0 ]
  [ -f "$T/ext/dev-sessions/s1/state.json" ]
  [ ! -e "$T/ext/dev-sessions/discard-log.jsonl" ]
}

@test "dev-session-discard: .claude enlazado fuera del workspace se rechaza (r1 P1)" {
  mkdir -p "$T/ws/output/dev-sessions" "$T/ext/sessions"
  : > "$T/ext/sessions/s1.lock"
  ln -s "$T/ext" "$T/ws/.claude"
  run env CLAUDE_PROJECT_DIR="$T/ws" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1
  [ "$status" -ne 0 ]
  [ -f "$T/ext/sessions/s1.lock" ]
}

@test "dev-session-discard: lock que es symlink se rechaza" {
  mkdir -p "$T/.claude/sessions" "$T/output/dev-sessions"
  : > "$T/objetivo"
  ln -s "$T/objetivo" "$T/.claude/sessions/s1.lock"
  run env CLAUDE_PROJECT_DIR="$T" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1
  [ "$status" -ne 0 ]
  [ -f "$T/objetivo" ]
}

# --- r1 P1: output enlazado fuera del repo en loop-state-prune ---

@test "loop-state-prune: output enlazado fuera del repo se rechaza (r1 P1)" {
  mkdir -p "$T/scripts" "$T/ext/loop-state/sk"
  cp "$REPO_ROOT/scripts/loop-state-prune.sh" "$T/scripts/"
  printf '# Loop State — sk\n\n## High Priority\n\n- [ ] agent/rama-inexistente — hecha\n\n## Recently Resolved\n\n' > "$T/ext/loop-state/sk/STATE.md"
  before="$(cat "$T/ext/loop-state/sk/STATE.md")"
  ln -s "$T/ext" "$T/output"
  run bash "$T/scripts/loop-state-prune.sh" --skill sk
  [ "$status" -ne 0 ]
  [ "$(cat "$T/ext/loop-state/sk/STATE.md")" = "$before" ]
}

# --- r1 P1: tombstone con padre inexistente fuera del workspace ---

@test "memory-prune --apply: --tombstone en directorio inexistente fuera del workspace se rechaza (r1 P1)" {
  mkdir -p "$T/ws/output" "$T/fuera"
  printf '{"id":"a","confidence":0.1,"ts":"2000-01-01T00:00:00Z"}\n' > "$T/ws/output/.memory-store.jsonl"
  run env PROJECT_ROOT="$T/ws" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --confidence-threshold 1 --age-days 0 --tombstone "$T/fuera/nuevo/tomb.jsonl"
  [ "$status" -ne 0 ]
  [ ! -e "$T/fuera/nuevo" ]
}

# --- r2 P1-A: ".." tras un componente inexistente no puede saltarse el confinamiento ---

@test "memory-prune --apply: --tombstone con .. tras componente inexistente se rechaza (r2 P1)" {
  mkdir -p "$T/ws/output"
  printf '{"id":"a","confidence":0.1,"ts":"2000-01-01T00:00:00Z"}\n' > "$T/ws/output/.memory-store.jsonl"
  run env PROJECT_ROOT="$T/ws" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --confidence-threshold 1 --age-days 0 --tombstone "$T/ws/nx/../../fuera2/tomb.jsonl"
  [ "$status" -ne 0 ]
  [ ! -e "$T/fuera2" ]
}

@test "memory-prune --apply: --store con .. se rechaza (r2 P1)" {
  mkdir -p "$T/ws/output" "$T/fuera2"
  printf '{"id":"a"}\n' > "$T/fuera2/store.jsonl"
  run env PROJECT_ROOT="$T/ws" SAVIA_TEST_MODE=true bash "$REPO_ROOT/scripts/memory-prune.sh" --apply --store "$T/ws/nx/../../fuera2/store.jsonl"
  [ "$status" -ne 0 ]
  [ "$(cat "$T/fuera2/store.jsonl")" = '{"id":"a"}' ]
}

# --- r2 P1-B: discard-log.jsonl y .discarded no pueden ser symlinks ---

@test "dev-session-discard: discard-log.jsonl symlink se rechaza sin escribir fuera (r2 P1)" {
  mkdir -p "$T/ws/.claude/sessions" "$T/ws/output/dev-sessions/s1"
  echo '{}' > "$T/ws/output/dev-sessions/s1/state.json"
  : > "$T/victima.txt"
  ln -s "$T/victima.txt" "$T/ws/output/dev-sessions/discard-log.jsonl"
  run env CLAUDE_PROJECT_DIR="$T/ws" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1 x
  [ "$status" -ne 0 ]
  [ ! -s "$T/victima.txt" ]
}

@test "dev-session-discard: state.json.discarded symlink se rechaza (r2 P1)" {
  mkdir -p "$T/ws/.claude/sessions" "$T/ws/output/dev-sessions/s1"
  echo '{}' > "$T/ws/output/dev-sessions/s1/state.json"
  : > "$T/victima2.txt"
  ln -s "$T/victima2.txt" "$T/ws/output/dev-sessions/s1/state.json.discarded"
  run env CLAUDE_PROJECT_DIR="$T/ws" bash "$REPO_ROOT/scripts/dev-session-discard.sh" s1 x
  [ "$status" -ne 0 ]
  [ ! -s "$T/victima2.txt" ]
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

@test "session-cleanup cleanup: symlink como fichero de pids no se sigue ni se borra" {
  mkdir -p "$T/output"
  : > "$T/objetivo"
  ln -s "$T/objetivo" "$T/output/.session-pids-x.json"
  run env SAVIA_PIDS_FILE="$T/output/.session-pids-x.json" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ -f "$T/objetivo" ]
  [ -L "$T/output/.session-pids-x.json" ]
  [[ "$output" == *WARNING* ]]
}

@test "session-cleanup cleanup: pids con nombre valido fuera de output/ no se borra (r1 P2)" {
  mkdir -p "$T/fuera"
  echo '{"pids":[]}' > "$T/fuera/.session-pids-z.json"
  run env SAVIA_PIDS_FILE="$T/fuera/.session-pids-z.json" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ -f "$T/fuera/.session-pids-z.json" ]
}

@test "session-cleanup cleanup: output ajeno al repo no se borra (r2 P2)" {
  mkdir -p "$T/repo/output" "$T/otro/output"
  echo '{"pids":[]}' > "$T/otro/output/.session-pids-z.json"
  run env PROJECT_ROOT="$T/repo" SAVIA_PIDS_FILE="$T/otro/output/.session-pids-z.json" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ -f "$T/otro/output/.session-pids-z.json" ]
}

@test "session-cleanup cleanup: pids propio en output/ si se borra" {
  mkdir -p "$T/output"
  echo '{"pids":[]}' > "$T/output/.session-pids-ok.json"
  run env PROJECT_ROOT="$T" SAVIA_PIDS_FILE="$T/output/.session-pids-ok.json" bash "$REPO_ROOT/scripts/session-cleanup.sh" cleanup
  [ ! -e "$T/output/.session-pids-ok.json" ]
}

# --- P2.4 loop-state-prune: la poda se ejercita de verdad ---

mk_state() {
  mkdir -p "$T/scripts" "$T/output/loop-state/sk"
  cp "$REPO_ROOT/scripts/loop-state-prune.sh" "$T/scripts/"
  # La poda aborta si no puede consultar el remoto: repo con un origin vacio.
  git init -q --bare "$T/origin.git"; git init -q "$T"; git -C "$T" remote add origin "$T/origin.git"
  # agent/rama-inexistente no existe ni local ni remota -> se resuelve.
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
  [ "$(grep -c 'vieja-2' "$f")" -eq 0 ]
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
