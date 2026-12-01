#!/usr/bin/env bats
# SPEC-146, enmienda 2026-12-01 — el ecosystem-watcher vigila el catálogo oficial
# de plugins (anthropics/claude-plugins-official) con señal propia de licencia,
# permisos (hooks, MCP, permisos de tools) y telemetría en los manifiestos.
# Ref: docs/propuestas/SPEC-146-awesome-repos-monthly-watcher.md

set -uo pipefail

REPO_ROOT="${BATS_TEST_DIRNAME}/.."
SIGNALS="$REPO_ROOT/scripts/ecosystem-manifest-signals.sh"
MKT_WATCH="$REPO_ROOT/scripts/ecosystem-marketplace-watch.sh"
LIST="$REPO_ROOT/docs/rules/domain/ecosystem-watch-list.yaml"
FIX="$REPO_ROOT/tests/fixtures/ecosystem-watcher"
OFFICIAL="anthropics/claude-plugins-official"

setup() {
  TMPDIR="$(mktemp -d -t spec146p-XXXXXX)"
  export TMPDIR
}

teardown() {
  [[ -n "${TMPDIR:-}" && -d "$TMPDIR" ]] && rm -rf "$TMPDIR"
}

# ── Watch list ───────────────────────────────────────────────────────────────

@test "watch list incluye el catálogo oficial de plugins con señal de manifiestos" {
  run awk -v r="$OFFICIAL" '
    /^  - github:/ { cur = $3 }
    cur == r && /manifest_signals: *true/ { found = 1 }
    END { exit found ? 0 : 1 }' "$LIST"
  [ "$status" -eq 0 ]
}

# ── Señales de manifiesto (AC-2 de la enmienda) ──────────────────────────────

@test "AC-2: un hooks nuevo en el manifiesto produce la señal permisos" {
  run bash "$SIGNALS" "$FIX/marketplace-base.json" "$FIX/marketplace-hooks.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**permisos**: añadido"* ]]
  [[ "$output" == *"alpha-review"*"hooks"* ]]
  # Un bloque de hooks con varias hojas se agrupa en una sola señal.
  [ "$(grep -c 'permisos' <<< "$output")" -eq 1 ]
}

@test "cambio de licencia produce la señal licencia" {
  jq '.plugins[1].license = "GPL-3.0"' "$FIX/marketplace-base.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$FIX/marketplace-base.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**licencia**: cambiado"*"beta-format"* ]]
}

@test "clave de telemetría nueva produce la señal telemetría" {
  jq '.plugins[0].telemetry = {"enabled": true}' "$FIX/marketplace-base.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$FIX/marketplace-base.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**telemetría**: añadido"* ]]
}

@test "mcpServers nuevo en plugin.json produce la señal permisos" {
  run bash "$SIGNALS" "$FIX/beta-plugin-old.json" "$FIX/beta-plugin-new.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**permisos**: añadido"*"mcpServers"* ]]
}

# ── Negativos y bordes ───────────────────────────────────────────────────────

@test "negativo: cambio de descripción o versión no produce señal" {
  jq '.plugins[0].description = "otra" | .plugins[0].version = "9.9.9"' \
    "$FIX/marketplace-base.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$FIX/marketplace-base.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "borde: reordenar los plugins no produce señales falsas" {
  jq '.plugins |= reverse' "$FIX/marketplace-hooks.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$FIX/marketplace-hooks.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "borde: manifiesto anterior ausente cuenta como vacío" {
  run bash "$SIGNALS" "$TMPDIR/no-existe.json" "$FIX/marketplace-hooks.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"**permisos**: añadido"* ]]
  [[ "$output" == *"**licencia**: añadido"* ]]
}

@test "negativo: JSON ilegible falla con estado distinto de cero" {
  printf '{ roto' > "$TMPDIR/bad.json"
  run bash "$SIGNALS" "$FIX/marketplace-base.json" "$TMPDIR/bad.json"
  [ "$status" -ne 0 ]
}

@test "negativo: sin argumentos muestra uso y falla" {
  run bash "$SIGNALS"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Uso"* ]]
}

# ── Extremo a extremo con gh simulado (AC-1 y AC-3 de la enmienda) ───────────

run_watch_stubbed() {
  mkdir -p "$TMPDIR/.claude" "$TMPDIR/output" "$TMPDIR/.savia-memory/ecosystem-snapshots"
  cp -r "$REPO_ROOT/.claude/skills" "$TMPDIR/.claude/"
  mkdir -p "$TMPDIR/scripts" "$TMPDIR/docs/rules/domain"
  cp "$SIGNALS" "$MKT_WATCH" "$TMPDIR/scripts/"
  cp "$LIST" "$TMPDIR/docs/rules/domain/"
  echo "2026-11-01T00:00:00Z" > "$TMPDIR/.savia-memory/ecosystem-snapshots/last-run.txt"
  # Sin red: gh es el stub y curl falla siempre (los docs no se descargan).
  mkdir -p "$TMPDIR/bin"
  ln -s "$FIX/bin/gh" "$TMPDIR/bin/gh"
  ln -s "$(command -v false)" "$TMPDIR/bin/curl"
  ln -s "$(command -v jq)" "$TMPDIR/bin/jq"
  GH_STUB_FIXTURES="$FIX" GH_STUB_LOG="$TMPDIR/gh.log" \
    PATH="$TMPDIR/bin:/usr/bin:/bin" REPO_ROOT="$TMPDIR" \
    bash "$TMPDIR/.claude/skills/ecosystem-watcher/scripts/run-watch.sh" >/dev/null 2>&1
  REPORT="$(ls "$TMPDIR"/output/research-skills-update-*.md)"
}

@test "AC-1: el informe mensual lista commits y releases del catálogo oficial" {
  run_watch_stubbed
  run cat "$REPORT"
  [[ "$output" == *"### Repo: $OFFICIAL"* ]]
  [[ "$output" == *'`bbbbbbb` Add hooks to alpha-review'* ]]
  [[ "$output" == *'`ccccccc` beta-format: MCP server'* ]]
  [[ "$output" == *"v2026.11.15"* ]]
  [[ "$output" != *"v2026.09.01"* ]]
}

@test "AC-2 e2e: el informe trae señales de hooks, MCP y manifiesto del marketplace" {
  run_watch_stubbed
  run cat "$REPORT"
  [[ "$output" == *"Señales de manifiesto"* ]]
  [[ "$output" == *"**permisos**: añadido"*"plugins/alpha-review/hooks/hooks.json"* ]]
  [[ "$output" == *"mcpServers"* ]]
  [[ "$output" != *"README.md"* ]]
}

@test "AC-3: el vigilante no instala plugins; solo hace lecturas por gh api" {
  run_watch_stubbed
  [ -s "$TMPDIR/gh.log" ]
  grep -q "^api repos/$OFFICIAL/git/trees/" "$TMPDIR/gh.log"
  run grep -v '^api ' "$TMPDIR/gh.log"
  [ "$status" -ne 0 ]
  run grep -nE 'plugin (install|add)|marketplace add|/plugin install' "$MKT_WATCH" "$SIGNALS"
  [ "$status" -ne 0 ]
}

@test "fail-safe: un fallo del catálogo no aborta el run ni el resto del informe" {
  run_watch_stubbed
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/vacio" run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  run cat "$REPORT"
  [[ "$output" == *"## Stats"* ]]
}
