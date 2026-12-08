#!/usr/bin/env bats
# G2 de pre-tribunal-gates.sh: la autoridad de la revisora sale de GitHub, no de un fichero local.
#
# Rediseño «Validar con GitHub» (HOLD de Codex en #1796): G2 sigue leyendo el handle de
# ~/.savia/preferences.yaml, pero solo lo acepta si
#   gh api repos/<owner>/<repo>/collaborators/<handle>/permission
# devuelve write, maintain o admin. Rechaza cuentas bot y la identidad con la que el agente
# firma o empuja (salvo la operadora única del repositorio). Falla cerrado, con el motivo.
# Todo con un gh falso (tests/fixtures/fake-gh.bash): sin red real.
# Ref: docs/migracion-revisora-fuera-workspace.md

load "fixtures/fake-gh"

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  W="$BATS_TEST_TMPDIR/w"
  mkdir -p "$W/scripts/lib"
  cp "$REPO/scripts/pre-tribunal-gates.sh" "$W/scripts/"
  cp "$REPO/scripts/savia-env.sh" "$W/scripts/"
  cp -r "$REPO/scripts/lib/." "$W/scripts/lib/"
  git -C "$W" init -q
  git -C "$W" remote add origin "$(printf 'https://%s/%s/%s.git' github.com org-test repo-test)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.savia"; chmod 700 "$HOME/.savia"
  unset SAVIA_AUTONOMOUS_REVIEWER AUTONOMOUS_REVIEWER SAVIA_AGENT_IDENTITY
  fake_gh_install
}

# prefs HANDLE → fichero de preferencias de la persona (700/600) con esa revisora
prefs() {
  printf 'autonomous_reviewer: "%s"\n' "$1" > "$HOME/.savia/preferences.yaml"
  chmod 600 "$HOME/.savia/preferences.yaml"
}

gate() { run bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'; }
gate_of() { echo "$output" | jq -r .gate; }

@test "G2 GitHub: colaborador con write pasa, y se pregunta por owner/repo del remoto origin" {
  prefs "@ana"; fake_gh_perm ana write
  gate
  [ "$status" -eq 0 ]
  grep -qx 'api repos/org-test/repo-test/collaborators/ana/permission' "$FAKE_GH_LOG"
}

@test "G2 GitHub: maintain y admin también pasan" {
  for p in maintain admin; do
    prefs "@ana"; fake_gh_perm ana "$p"
    gate
    [ "$status" -eq 0 ]
  done
}

@test "G2 GitHub: permiso read bloquea y el motivo dice el permiso" {
  prefs "@ana"; fake_gh_perm ana read
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"read"* ]]
}

@test "G2 GitHub: permiso none o triage bloquean" {
  for p in none triage; do
    prefs "@ana"; fake_gh_perm ana "$p"
    gate
    [ "$status" -eq 1 ]
    [ "$(gate_of)" = "G2" ]
  done
}

@test "G2 GitHub: 404 (no es colaboradora) bloquea con el motivo" {
  prefs "@ana"   # sin fake_gh_perm: gh responde 404
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"404"* || "$output" == *"colaborador"* ]]
}

@test "G2 GitHub: cuenta bot (type Bot) bloquea aunque tenga write" {
  prefs "@ci-helper"; fake_gh_perm ci-helper write Bot
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"bot"* ]]
}

@test "G2 GitHub: handle con sufijo [bot] bloquea como bot" {
  prefs "@dependabot[bot]"; fake_gh_perm "dependabot[bot]" write Bot
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"bot"* ]]
}

@test "G2 GitHub: identidad declarada del agente (SAVIA_AGENT_IDENTITY) bloquea, aunque sea la única con write" {
  prefs "@agente-bot-x"; fake_gh_perm agente-bot-x write
  run env SAVIA_AGENT_IDENTITY="agente-bot-x" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"agente"* ]]
}

@test "G2 GitHub: la cuenta con la que gh empuja bloquea si hay más personas con write (no es operadora única)" {
  prefs "@agente-cuenta"; fake_gh_perm agente-cuenta write
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"empuja"* || "$output" == *"firma"* ]]
}

@test "G2 GitHub: el correo noreply de git del agente (id+login@users.noreply.github.com) bloquea" {
  prefs "@cuenta-git"; fake_gh_perm cuenta-git write
  git -C "$W" config user.email "12345+cuenta-git@users.noreply.github.com"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 GitHub: operadora única, autora y revisora a la vez, pasa" {
  prefs "@operadora"; fake_gh_perm operadora admin
  printf '[]' > "$FAKE_GH_DIR/collaborators.json"; fake_gh_collab operadora User admin
  fake_gh_whoami operadora User
  git -C "$W" config user.email "1+operadora@users.noreply.github.com"
  gate
  [ "$status" -eq 0 ]
}

@test "G2 GitHub: la operadora única no vale si el agente la declara como su identidad" {
  prefs "@operadora"; fake_gh_perm operadora admin
  printf '[]' > "$FAKE_GH_DIR/collaborators.json"; fake_gh_collab operadora User admin
  fake_gh_whoami operadora User
  run env SAVIA_AGENT_IDENTITY="operadora" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 GitHub: gh que falla (sin red) bloquea y dice qué falta" {
  prefs "@ana"; fake_gh_perm ana write; fake_gh_fail
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"GitHub"* ]]
}

@test "G2 GitHub: gh sin autenticación bloquea" {
  prefs "@ana"; fake_gh_perm ana write; fake_gh_unauth
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"autentic"* ]]
}

@test "G2 GitHub: sin gh instalado bloquea y lo dice" {
  # savia-env.sh falso: con un PATH mínimo el real no resuelve; aquí solo importa la falta de gh.
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "@ana"\n' > "$W/scripts/savia-env.sh"
  local nogh="$BATS_TEST_TMPDIR/nogh"; mkdir -p "$nogh"
  for t in bash env tr dirname cat sed grep python3 git jq timeout stat; do
    ln -s "$(command -v "$t")" "$nogh/$t" 2>/dev/null || true
  done
  run env PATH="$nogh" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"gh"* ]]
}

@test "G2 GitHub: sin remoto origin de GitHub bloquea" {
  prefs "@ana"; fake_gh_perm ana write
  git -C "$W" remote remove origin
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"origin"* ]]
}

@test "G2 GitHub: handle vacío bloquea sin llamar a GitHub" {
  prefs ""
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 GitHub: handles con inyección bloquean sin ejecutar nada ni llamar a GitHub" {
  local sentinel="$BATS_TEST_TMPDIR/pwned"
  for h in 'x;rm -rf /' '../etc' 'a/b' "x\$(touch $sentinel)" "x\`touch $sentinel\`" 'x&&y' '-n' 'a%2fb'; do
    prefs "@$h"
    # el stub del hogar de la persona es el origen: se prueba la puerta con la revisora tal cual
    run env SAVIA_AUTONOMOUS_REVIEWER= bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
    [ "$status" -eq 1 ]
    [ "$(gate_of)" = "G2" ]
  done
  [ ! -e "$sentinel" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 GitHub: handle con inyección entregado por un savia-env que lo imprime tal cual tampoco se ejecuta" {
  local sentinel="$BATS_TEST_TMPDIR/pwned2"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "x;touch $sentinel" > "$W/scripts/savia-env.sh"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [ ! -e "$sentinel" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 GitHub: el centinela @local-user sigue siendo «sin revisora» y no llama a GitHub" {
  prefs "@local-user"; fake_gh_perm local-user write
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 GitHub: escribir preferences.yaml no concede nada por sí solo" {
  # Una cuenta sin permiso en GitHub no pasa por mucho que el fichero la nombre.
  prefs "@intrusa"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 GitHub: no hay caché: dos ejecuciones preguntan las dos a GitHub" {
  prefs "@ana"; fake_gh_perm ana write
  gate; [ "$status" -eq 0 ]
  gate; [ "$status" -eq 0 ]
  [ "$(grep -c 'collaborators/ana/permission' "$FAKE_GH_LOG")" -eq 2 ]
  # y si ahora GitHub dice read, bloquea: nada se queda recordado
  fake_gh_perm ana read
  gate
  [ "$status" -eq 1 ]
}

@test "G2 GitHub: SAVIA_AUTONOMOUS_REVIEWER prefijada no sustituye al fichero" {
  prefs "@ana"; fake_gh_perm ana read; fake_gh_perm suplantada write
  run env SAVIA_AUTONOMOUS_REVIEWER="@suplantada" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  ! grep -q suplantada "$FAKE_GH_LOG"
}
