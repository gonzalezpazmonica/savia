#!/usr/bin/env bats
# Auditoría externa 2026-12 (contexto/frescura): detector de erosión y snapshot
# no pueden declarar éxito ante errores. Todo en directorio temporal.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  EROSION="$REPO_ROOT/scripts/context-erosion-detect.sh"
  SNAP="$REPO_ROOT/scripts/context-snapshot.sh"
  T="$(mktemp -d)"
}

teardown() { rm -rf "$T"; }

mk_snaps() {
  mkdir -p "$T/snaps"
  echo '{"ts":"2026-01-01T00:00:00Z","file":"f","lines":100,"bytes":1000,"md5":"a"}' > "$T/snaps/snapshot-20260101.json"
  echo '{"ts":"2026-01-02T00:00:00Z","file":"f","lines":10,"bytes":100,"md5":"b"}' > "$T/snaps/snapshot-20260102.json"
}

@test "erosion: --snapshot-dir con caída 90% detecta erosión (exit 1)" {
  mk_snaps
  PROJECT_ROOT="$T" run bash "$EROSION" --snapshot-dir "$T/snaps"
  [ "$status" -eq 1 ]
  [[ "$output" == *"EROSION DETECTED"* ]]
}

@test "erosion: sin snapshots suficientes no dice 'No erosion' (fail-closed, exit 2)" {
  mkdir -p "$T/snaps"
  echo '{"ts":"x","file":"f","lines":1,"bytes":1,"md5":"a"}' > "$T/snaps/snapshot-1.json"
  PROJECT_ROOT="$T" run bash "$EROSION" --snapshot-dir "$T/snaps"
  [ "$status" -eq 2 ]
  [[ "$output" != *"No erosion detected"* ]]
}

@test "erosion: ruta que no es directorio falla, no 'sin erosión'" {
  PROJECT_ROOT="$T" run bash "$EROSION" --snapshot-dir "$T/no-existe"
  [ "$status" -eq 2 ]
  [[ "$output" != *"No erosion detected"* ]]
}

@test "snapshot: load con last-session.json vacío y reciente no es fresco" {
  : > "$T/last-session.json"
  CONTEXT_CACHE_DIR="$T" run bash "$SNAP" load
  [[ "$output" == *'"status":"stale"'* ]]
}

@test "snapshot: load con JSON inválido y reciente no es fresco" {
  echo 'no json {' > "$T/last-session.json"
  CONTEXT_CACHE_DIR="$T" run bash "$SNAP" load
  [[ "$output" == *'"status":"stale"'* ]]
}

@test "snapshot: save + load devuelve JSON válido" {
  CONTEXT_CACHE_DIR="$T" run bash "$SNAP" save
  [ "$status" -eq 0 ]
  CONTEXT_CACHE_DIR="$T" run bash "$SNAP" load
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert "branch" in d'
}

@test "snapshot: save con directorio imposible falla y no dice 'saved'" {
  CONTEXT_CACHE_DIR=/dev/null/subdir run bash "$SNAP" save
  [ "$status" -ne 0 ]
  [[ "$output" != *"Snapshot saved"* ]]
}

@test "snapshot: HEAD desacoplado guarda rama no vacía y load lo da por fresco" {
  mkdir -p "$T/repo/scripts"
  cp "$SNAP" "$T/repo/scripts/context-snapshot.sh"
  git -C "$T/repo" init -q
  git -C "$T/repo" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  git -C "$T/repo" checkout -q --detach
  CONTEXT_CACHE_DIR="$T/cache" run bash "$T/repo/scripts/context-snapshot.sh" save
  [ "$status" -eq 0 ]
  CONTEXT_CACHE_DIR="$T/cache" run bash "$T/repo/scripts/context-snapshot.sh" load
  [[ "$output" != *'"status":"stale"'* ]]
  echo "$output" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["branch"]'
}

@test "erosion: --file con un solo snapshot es desconocido (exit 2), no 'No erosion'" {
  echo hola > "$T/ctx.md"
  PROJECT_ROOT="$T" run bash "$EROSION" --file "$T/ctx.md"
  [ "$status" -eq 2 ]
  [[ "$output" != *"No erosion detected"* ]]
}
