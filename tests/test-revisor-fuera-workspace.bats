#!/usr/bin/env bats
# La identidad de la revisora autónoma no sale del workspace (riesgo de autoridad).
#
# Antes, scripts/savia-env.sh leía AUTONOMOUS_REVIEWER de
# .claude/rules/pm-config.local.md (gitignorado, escribible por cualquier agente
# del workspace) y, en su defecto, del user.email de la config local de git del
# repo (`git config user.email`, también al alcance del agente). Un agente podía
# nombrarse revisora a sí mismo. Ahora solo cuentan el entorno de la persona
# (SAVIA_AUTONOMOUS_REVIEWER) y ~/.savia/preferences.yaml, propiedad del usuario,
# sin escritura para grupo ni otros y fuera del workspace.
#
# Todo corre en `env -i` con HOME y workspace temporales: nada lee la
# configuración real ni toca red.
# Ref: docs/rules/domain/autonomous-safety-reference.md

SCRIPT="scripts/savia-env.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.." || exit 1
  REPO="$(pwd)"
  T="$(mktemp -d)"
  export T
  mkdir -p "$T/home/.savia" "$T/ws/.claude/rules"
  git -C "$T/ws" init -q
  git -C "$T/ws" -c user.name=t -c user.email=t@t.t commit -q --allow-empty -m base
}

teardown() {
  rm -rf "$T"
}

# reviewer_as HOME -- [VAR=val ...]  → resolución de la revisora para una persona con ese HOME
reviewer_as() {
  local home="$1"; shift
  [[ "${1:-}" == "--" ]] && shift
  env -i PATH="$PATH" HOME="$home" SAVIA_WORKSPACE_DIR="$T/ws" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null "$@" \
    bash "$REPO/$SCRIPT" reviewer 2>"$T/stderr"
}

plant_workspace_reviewer() {
  echo "AUTONOMOUS_REVIEWER = \"$1\"" > "$T/ws/.claude/rules/pm-config.local.md"
}

prefs_for() {  # prefs_for HOME handle
  mkdir -p "$1/.savia"
  chmod 700 "$1/.savia"
  printf 'autonomous_reviewer: "%s"\n' "$2" > "$1/.savia/preferences.yaml"
  chmod 600 "$1/.savia/preferences.yaml"
}

# ── el workspace no da autoridad ─────────────────────────────────────────────

@test "workspace: AUTONOMOUS_REVIEWER en pm-config.local.md no nombra revisora y avisa" {
  plant_workspace_reviewer "@intrusa"
  run reviewer_as "$T/home"
  [ "$status" -eq 0 ]
  [ "$output" = "@local-user" ]
  grep -q "pm-config.local.md" "$T/stderr"
  grep -q "preferences.yaml" "$T/stderr"
}

@test "workspace: con preferencias de la persona, gana ~/.savia y no el workspace" {
  plant_workspace_reviewer "@intrusa"
  prefs_for "$T/home" "@ana"
  run reviewer_as "$T/home"
  [ "$output" = "@ana" ]
}

@test "workspace: el user.email de la config local de git del repo no da autoridad" {
  git -C "$T/ws" config user.email "intrusa@example.invalid"
  run reviewer_as "$T/home"
  [ "$output" = "@local-user" ]
}

@test "workspace: HOME dentro del workspace → ~/.savia no cuenta y avisa" {
  mkdir -p "$T/ws/fakehome"
  prefs_for "$T/ws/fakehome" "@intrusa"
  run reviewer_as "$T/ws/fakehome"
  [ "$output" = "@local-user" ]
  grep -q "workspace" "$T/stderr"
}

@test "workspace: preferences.yaml enlazado a un fichero del workspace no cuenta" {
  printf 'autonomous_reviewer: "@intrusa"\n' > "$T/ws/prefs.yaml"
  ln -s "$T/ws/prefs.yaml" "$T/home/.savia/preferences.yaml"
  run reviewer_as "$T/home"
  [ "$output" = "@local-user" ]
}

@test "workspace: ~/.savia enlazado a un directorio del workspace no cuenta" {
  mkdir -p "$T/ws/dot-savia" "$T/h2"
  printf 'autonomous_reviewer: "@intrusa"\n' > "$T/ws/dot-savia/preferences.yaml"
  chmod 600 "$T/ws/dot-savia/preferences.yaml"
  ln -s "$T/ws/dot-savia" "$T/h2/.savia"
  run reviewer_as "$T/h2"
  [ "$output" = "@local-user" ]
}

# ── permisos del fichero de la persona ───────────────────────────────────────

@test "permisos: preferences.yaml escribible por otros no da autoridad y avisa" {
  prefs_for "$T/home" "@ana"
  chmod 666 "$T/home/.savia/preferences.yaml"
  run reviewer_as "$T/home"
  [ "$output" = "@local-user" ]
  grep -q "permisos" "$T/stderr"
}

@test "permisos: preferences.yaml escribible por el grupo no da autoridad" {
  prefs_for "$T/home" "@ana"
  chmod 620 "$T/home/.savia/preferences.yaml"
  run reviewer_as "$T/home"
  [ "$output" = "@local-user" ]
}

@test "permisos: directorio ~/.savia escribible por otros no da autoridad" {
  prefs_for "$T/home" "@ana"
  chmod 777 "$T/home/.savia"
  run reviewer_as "$T/home"
  [ "$output" = "@local-user" ]
}

@test "permisos: preferences.yaml 600 de la persona sí nombra revisora, sin avisos" {
  prefs_for "$T/home" "@ana"
  run reviewer_as "$T/home"
  [ "$output" = "@ana" ]
  [ ! -s "$T/stderr" ]
}

@test "entorno: SAVIA_AUTONOMOUS_REVIEWER de la persona gana sobre todo" {
  plant_workspace_reviewer "@intrusa"
  prefs_for "$T/home" "@ana"
  run reviewer_as "$T/home" -- SAVIA_AUTONOMOUS_REVIEWER=@env
  [ "$output" = "@env" ]
}

# ── multioperador: nadie hereda la autoridad de otra persona ─────────────────

@test "multioperador: dos personas en el mismo workspace resuelven cada una la suya" {
  prefs_for "$T/ana" "@ana"
  prefs_for "$T/bea" "@bea"
  run reviewer_as "$T/ana"; [ "$output" = "@ana" ]
  run reviewer_as "$T/bea"; [ "$output" = "@bea" ]
}

@test "multioperador: la configuración de Ana con savia-setup no da autoridad a Bea" {
  mkdir -p "$T/root/.claude/rules" "$T/ana/.savia" "$T/bea/.savia"
  echo '{"mcp":{}}' > "$T/root/opencode.json"
  echo '{"autonomy":{"autonomous_reviewer":"@ana"}}' > "$T/ana.json"
  env SAVIA_HOME_OVERRIDE="$T/ana/.savia" bash "$REPO/scripts/savia-setup.sh" --root "$T/root" autonomy --answers "$T/ana.json"
  # Bea trabaja en el mismo workspace con su propio HOME y sin configurar nada.
  run env -i PATH="$PATH" HOME="$T/bea" SAVIA_WORKSPACE_DIR="$T/root" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null bash "$REPO/$SCRIPT" reviewer
  [ "$output" = "@local-user" ]
  # Ana sí la tiene, desde su ~/.savia.
  run env -i PATH="$PATH" HOME="$T/ana" SAVIA_WORKSPACE_DIR="$T/root" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null bash "$REPO/$SCRIPT" reviewer
  [ "$output" = "@ana" ]
}

@test "savia-setup: la revisora va a ~/.savia/preferences.yaml (600), no al workspace" {
  mkdir -p "$T/root/.claude/rules" "$T/sv"
  echo '{"mcp":{}}' > "$T/root/opencode.json"
  echo '{"autonomy":{"autonomous_reviewer":"@ana","research_notify":"canal"}}' > "$T/a.json"
  run env SAVIA_HOME_OVERRIDE="$T/sv" bash "$REPO/scripts/savia-setup.sh" --root "$T/root" autonomy --answers "$T/a.json"
  [ "$status" -eq 0 ]
  grep -qx 'autonomous_reviewer: "@ana"' "$T/sv/preferences.yaml"
  [ "$(stat -c %a "$T/sv/preferences.yaml" 2>/dev/null || stat -f %Lp "$T/sv/preferences.yaml")" = "600" ]
  ! grep -q '^AUTONOMOUS_REVIEWER' "$T/root/.claude/rules/pm-config.local.md" 2>/dev/null
  # Una segunda pasada reemplaza el valor sin duplicar la clave.
  echo '{"autonomy":{"autonomous_reviewer":"@otra"}}' > "$T/b.json"
  env SAVIA_HOME_OVERRIDE="$T/sv" bash "$REPO/scripts/savia-setup.sh" --root "$T/root" autonomy --answers "$T/b.json" >/dev/null
  [ "$(grep -c '^autonomous_reviewer:' "$T/sv/preferences.yaml")" = "1" ]
  grep -qx 'autonomous_reviewer: "@otra"' "$T/sv/preferences.yaml"
}
