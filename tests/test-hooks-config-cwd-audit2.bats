#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (config-snapshot, cwd-changed, staleness, config-reload).
# Todo en directorios temporales; nunca toca ~/.savia ni repos reales.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  ROOT="$PWD"
  export TMPDIR="$BATS_TEST_TMPDIR"
  export HOME="$TMPDIR/home"; mkdir -p "$HOME"
}
teardown() { cd /; }

# P1: el hook de snapshot no ejecuta scripts del workspace activo
@test "P1: config-snapshot-hook no ejecuta scripts/config-snapshot.sh del CLAUDE_PROJECT_DIR" {
  evil="$TMPDIR/evil"; mkdir -p "$evil/scripts" "$evil/.claude"
  printf '#!/usr/bin/env bash\ntouch "%s/PWNED"\n' "$TMPDIR" > "$evil/scripts/config-snapshot.sh"
  echo '{}' > "$evil/opencode.json"
  export SAVIA_CONFIG_SNAPSHOT_DIR="$TMPDIR/snaps"
  run bash -c "printf '{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$evil/opencode.json\"}}' | CLAUDE_PROJECT_DIR='$evil' bash '$ROOT/.claude/hooks/config-snapshot-hook.sh'"
  [ "$status" -eq 0 ]
  [ ! -e "$TMPDIR/PWNED" ]
  # el script de confianza sí funcionó
  [ -d "$SAVIA_CONFIG_SNAPSHOT_DIR" ]
}

# P1: el estado de cwd no sigue enlaces simbólicos
@test "P1: cwd-changed-hook no sobrescribe el destino de un symlink en TMPDIR" {
  ws="$TMPDIR/ws"; mkdir -p "$ws/projects/alpha"
  victim="$TMPDIR/victim"; echo ORIGINAL > "$victim"
  sdir="$TMPDIR/st"; mkdir -p "$sdir"
  ln -s "$victim" "$sdir/savia-cwd-project-active"
  run env TMPDIR="$sdir" CLAUDE_PROJECT_DIR="$ws" CLAUDE_CWD="$ws/projects/alpha" bash "$ROOT/.claude/hooks/cwd-changed-hook.sh" <<< ""
  [ "$status" -eq 0 ]
  [ "$(cat "$victim")" = "ORIGINAL" ]
}

# P2: sin jq el hook de staleness marca obsoleto (fallo seguro) en vez de callar
nojq_path() {
  d="$TMPDIR/nojq"; mkdir -p "$d"
  for b in bash cat dirname date timeout mkdir touch sed tr head rm printf env; do
    p=$(command -v "$b") && ln -sf "$p" "$d/$b"
  done
  echo "$d"
}
@test "P2: file-changed-staleness sin jq marca .maps-stale" {
  repo="$TMPDIR/repo"; mkdir -p "$repo"
  p=$(nojq_path)
  run env -i PATH="$p" HOME="$HOME" CLAUDE_PROJECT_DIR="$repo" "$p/bash" "$ROOT/.claude/hooks/file-changed-staleness.sh" <<< '{"file_path":"/x.py"}'
  [ "$status" -eq 0 ]
  [ -f "$repo/.claude/.maps-stale" ]
}

# P2: el registro JSONL no admite entradas falsificadas por saltos de línea
@test "P2: config-reload escribe una sola línea JSON válida con ruta con saltos de línea" {
  repo="$TMPDIR/repo2"; mkdir -p "$repo"
  payload=$(jq -cn '{source:"user_settings",file_path:("x\n{\"ts\":\"forged\",\"source\":\"admin\",\"file\":\"injected\"}\n{\"pad\":\"")}')
  run env CLAUDE_PROJECT_DIR="$repo" bash "$ROOT/.claude/hooks/config-reload.sh" <<< "$payload"
  [ "$status" -eq 0 ]
  f="$repo/output/config-changes/changes.jsonl"
  [ "$(wc -l < "$f")" -eq 1 ]
  jq -e '.source == "user_settings"' "$f" >/dev/null
}

# Revisión r1, hallazgo 3: carrera entre la comprobación de symlink y mkdir.
# Un mkdir falso planta el symlink justo después de la comprobación; el hook
# debe volver a comprobar y no escribir en el destino del enlace.
@test "r1-3: cwd-changed-hook revalida el symlink tras mkdir (TOCTOU)" {
  ws="$TMPDIR/ws"; mkdir -p "$ws/projects/alpha"
  sdir="$TMPDIR/st"; mkdir -p "$sdir"
  target="$TMPDIR/target"; mkdir -p "$target"
  fake="$TMPDIR/fakebin"; mkdir -p "$fake"
  cat > "$fake/mkdir" <<FAKE
#!/bin/bash
for a in "\$@"; do
  case "\$a" in
    */savia-cwd-$(id -u)) ln -s "$target" "\$a"; exit 0 ;;
  esac
done
exec /bin/mkdir "\$@"
FAKE
  chmod +x "$fake/mkdir"
  run env PATH="$fake:$PATH" TMPDIR="$sdir" CLAUDE_PROJECT_DIR="$ws" CLAUDE_CWD="$ws/projects/alpha" bash "$ROOT/.claude/hooks/cwd-changed-hook.sh" <<< ""
  [ "$status" -eq 0 ]
  [ -L "$sdir/savia-cwd-$(id -u)" ]
  [ -z "$(ls -A "$target")" ]
}

# Revisión r1, hallazgo 4: el temporal no queda huérfano si falla el mv.
@test "r1-4: cwd-changed-hook no deja temporales .tmp.* si falla el mv" {
  ws="$TMPDIR/ws"; mkdir -p "$ws/projects/alpha"
  sdir="$TMPDIR/st"; st="$sdir/savia-cwd-$(id -u)"
  mkdir -p -m 700 "$st/project-active"   # un directorio hace fallar mv -T
  run env TMPDIR="$sdir" CLAUDE_PROJECT_DIR="$ws" CLAUDE_CWD="$ws/projects/alpha" bash "$ROOT/.claude/hooks/cwd-changed-hook.sh" <<< ""
  [ "$status" -eq 0 ]
  [ -z "$(find "$st" -maxdepth 1 -name '.tmp.*')" ]
}

# Revisión r1, hallazgo 4: sin variable ROOT muerta en config-snapshot-hook.
@test "r1-4: config-snapshot-hook no define ROOT sin uso" {
  run grep -cE '^ROOT=' "$ROOT/.claude/hooks/config-snapshot-hook.sh"
  [ "$output" = "0" ]
}
