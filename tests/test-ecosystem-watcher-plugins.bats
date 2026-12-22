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
  mkdir -p "$TMPDIR/scripts/lib"
  cp "$REPO_ROOT/scripts/lib/path-contain.sh" "$REPO_ROOT/scripts/lib/safe_rmtree.py" "$TMPDIR/scripts/lib/"
  cp "$LIST" "$TMPDIR/docs/rules/domain/"
  cp "$REPO_ROOT/scripts/lib/uint.sh" "$TMPDIR/scripts/lib/"
  echo "2026-11-01T00:00:00Z" > "$TMPDIR/.savia-memory/ecosystem-snapshots/last-run.txt"
  # Sin red: gh es el stub y curl falla siempre (los docs no se descargan).
  mkdir -p "$TMPDIR/bin"
  ln -s "$FIX/bin/gh" "$TMPDIR/bin/gh"
  ln -s "$(command -v false)" "$TMPDIR/bin/curl"
  ln -s "$(command -v jq)" "$TMPDIR/bin/jq"
  # WATCH_FIX permite lanzar el run con fixtures recortados (fallos simulados).
  GH_STUB_FIXTURES="${WATCH_FIX:-$FIX}" GH_STUB_LOG="$TMPDIR/gh.log" \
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

# ── Revisión r1: P2-1, P2-2 y P2-3 ───────────────────────────────────────────

# Copia de los fixtures en $TMPDIR/fx y bin con el stub de gh y jq.
stub_env() {
  cp -r "$FIX" "$TMPDIR/fx"
  mkdir -p "$TMPDIR/bin"
  ln -sf "$FIX/bin/gh" "$TMPDIR/bin/gh"
  ln -sf "$(command -v jq)" "$TMPDIR/bin/jq"
}

@test "P2-1: si falla la consulta del commit anterior no salen señales falsas de añadido" {
  stub_env
  rm "$TMPDIR/fx/commits-until.json"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"añadido"* ]]
}

@test "P2-1 borde: un repo sin historia anterior (respuesta []) sí compara contra vacío" {
  stub_env
  echo '[]' > "$TMPDIR/fx/commits-until.json"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" != *"no disponibles"* ]]
  [[ "$output" == *"**permisos**: añadido"* ]]
}

@test "P2-2 negativo: un plugin llamado hookify o metrics-dashboard no es señal por su nombre" {
  jq '.plugins[0].name = "hookify" | .plugins[1].name = "metrics-dashboard"' \
    "$FIX/marketplace-base.json" > "$TMPDIR/old.json"
  jq '.plugins[0].description = "otra" | .plugins[1].version = "9.9.9"' \
    "$TMPDIR/old.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$TMPDIR/old.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  # Un hooks real dentro de hookify sigue siendo señal, con el nombre en la ruta.
  jq '.plugins[0].hooks = {"PreToolUse": []}' "$TMPDIR/old.json" > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$TMPDIR/old.json" "$TMPDIR/new.json"
  [[ "$output" == *'**permisos**: añadido `plugins › hookify › hooks`'* ]]
}

@test "P2-2 negativo: cambiar solo la versión del plugin.json de hookify no es señal" {
  echo '{"plugin.json": {"plugins/hookify/.claude-plugin/plugin.json": {"name": "hookify", "version": "1.0.0"}}}' > "$TMPDIR/old.json"
  echo '{"plugin.json": {"plugins/hookify/.claude-plugin/plugin.json": {"name": "hookify", "version": "1.1.0"}}}' > "$TMPDIR/new.json"
  run bash "$SIGNALS" "$TMPDIR/old.json" "$TMPDIR/new.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "P2-3: con la página de 100 commits llena el recorte dice «70+ más»" {
  stub_env
  jq '[range(0; 100) as $i | .[0] | .sha = "bbbbbbb\($i)"]' \
    "$FIX/commits-since.json" > "$TMPDIR/fx/commits-since.json"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" == *"… y 70+ más"* ]]
}

@test "fail-safe: un fallo del catálogo no aborta el run ni el resto del informe" {
  run_watch_stubbed
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/vacio" run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  run cat "$REPORT"
  [[ "$output" == *"## Stats"* ]]
}

# ── Revisión r1 (re-pasada): P2-A y P2-C ─────────────────────────────────────

# Lanza el vigilante con un fixture quitado (fallo de red simulado en esa lectura).
watch_without() {
  stub_env
  rm "$TMPDIR/fx/$1"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
}

@test "P2-A: si falla la lectura del marketplace.json nuevo no salen licencias «eliminado»" {
  watch_without marketplace-hooks.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"eliminado"* ]]
  [[ "$output" != *"**licencia**"* ]]
}

@test "P2-A: si falla la lectura del marketplace.json anterior no sale todo como «añadido»" {
  watch_without marketplace-base.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"añadido"* ]]
}

@test "P2-A: si falla la lectura de un plugin.json nuevo se avisa en vez de callar la señal" {
  watch_without beta-plugin-new.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"eliminado"* ]]
}

@test "P2-A borde: un plugin.json ausente del árbol nuevo (plugin retirado) se compara contra vacío" {
  stub_env
  jq '.tree |= map(select(.path != "plugins/beta-format/.claude-plugin/plugin.json"))' \
    "$FIX/tree-new.json" > "$TMPDIR/fx/tree-new.json"
  rm "$TMPDIR/fx/beta-plugin-new.json"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" != *"no disponibles"* ]]
  [[ "$output" == *"Señales de manifiesto"* ]]
}

@test "P2-C: run-watch con el catálogo fallando avisa y completa el informe" {
  # Copia propia de los fixtures sin el commit anterior (run_watch_stubbed crea bin/).
  cp -r "$FIX" "$TMPDIR/fx"
  mv "$TMPDIR/fx/commits-until.json" "$TMPDIR/commits-until.fuera"
  WATCH_FIX="$TMPDIR/fx" run_watch_stubbed
  run cat "$REPORT"
  [[ "$output" == *"### Repo: $OFFICIAL"* ]]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" == *"## Stats"* ]]
}

# ── Revisión r1 (cadena reanudada, sobre 5f80e72): P2-1 y P2-2 ───────────────

# Lanza el vigilante con uno de los árboles marcado truncated y sin el
# plugin.json de alpha-review (la API lo ha dejado fuera del recorte).
watch_truncated() { # tree-new.json | tree-old.json
  stub_env
  jq '.truncated = true | .tree |= map(select(.path != "plugins/alpha-review/.claude-plugin/plugin.json"))' \
    "$FIX/$1" > "$TMPDIR/fx/$1"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
}

@test "r1b P2-1: con el árbol nuevo truncado se avisa y no salen señales falsas" {
  watch_truncated tree-new.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"truncado"* ]]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"eliminado"* ]]
  [[ "$output" != *"Señales de manifiesto"* ]]
}

@test "r1b P2-1: con el árbol anterior truncado se avisa y no salen señales falsas" {
  watch_truncated tree-old.json
  [ "$status" -eq 0 ]
  [[ "$output" == *"truncado"* ]]
  [[ "$output" == *"no disponibles"* ]]
  [[ "$output" != *"añadido"* ]]
  [[ "$output" != *"Señales de manifiesto"* ]]
}

# Añade una ruta al árbol nuevo (blob nuevo, ausente del anterior).
watch_with_new_path() {
  stub_env
  jq --arg p "$1" '.tree += [{"path": $p, "type": "blob", "sha": "z9"}]' \
    "$FIX/tree-new.json" > "$TMPDIR/fx/tree-new.json"
  PATH="$TMPDIR/bin:/usr/bin:/bin" GH_STUB_FIXTURES="$TMPDIR/fx" \
    run bash "$MKT_WATCH" "$OFFICIAL" "2026-11-01T00:00:00Z"
}

@test "r1b P2-2: un script de hook en un subdirectorio de hooks/ da señal permisos" {
  watch_with_new_path "plugins/beta-format/hooks/scripts/guard.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *'**permisos**: añadido `files › plugins/beta-format/hooks/scripts/guard.py`'* ]]
}

@test "r1b P2-2: un directorio hooks-handlers/ da señal permisos" {
  watch_with_new_path "plugins/beta-format/hooks-handlers/on-stop.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'**permisos**: añadido `files › plugins/beta-format/hooks-handlers/on-stop.sh`'* ]]
}

@test "r1b P2-2 negativo: un plugin llamado hooks-helper no es señal por su nombre" {
  watch_with_new_path "plugins/hooks-helper/README.md"
  [ "$status" -eq 0 ]
  [[ "$output" != *"hooks-helper"* ]]
  watch_with_new_path "external_plugins/hooks/docs/uso.md"
  [ "$status" -eq 0 ]
  [[ "$output" != *"external_plugins/hooks"* ]]
}
