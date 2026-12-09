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
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.savia"; chmod 700 "$HOME/.savia"
  unset SAVIA_AUTONOMOUS_REVIEWER AUTONOMOUS_REVIEWER SAVIA_AGENT_IDENTITY
  fake_gh_install
  # Copia de la puerta con el gh falso en SU lista de rutas fijas: la puerta real no lee variables.
  g2_make_gate "$W"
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

@test "G2 GitHub: el correo noreply de git del agente (formato id+login del dominio noreply de GitHub) bloquea" {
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

@test "G2 GitHub: sin gh instalado en las rutas fijas bloquea y lo dice" {
  prefs "@ana"; fake_gh_perm ana write
  mkdir -p "$BATS_TEST_TMPDIR/solo-git"; ln -s /usr/bin/git "$BATS_TEST_TMPDIR/solo-git/git"
  sed -i "s|^TOOL_DIRS = .*|TOOL_DIRS = (\"$BATS_TEST_TMPDIR/solo-git\",)|" "$W/scripts/lib/g2_github_reviewer.py"
  gate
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

# ── HOLD #1796 r2: el rc 0 de un ayudante no prueba que se ejecutó ─────────────
# Un validador sustituto solo se puede poner reescribiendo la ruta fija en la COPIA de la puerta.

fake_python_exit0() {  # python3 falso que sale con 0 sin ejecutar nada
  FAKEPY="$FAKE_GH_ROOT/fakepy"; mkdir -p "$FAKEPY"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKEPY/python3"; chmod +x "$FAKEPY/python3"
}

@test "G2 P1: un python3 falso en el PATH que sale con 0 no aprueba (permiso read sigue bloqueando)" {
  prefs "@ana"; fake_gh_perm ana read
  fake_python_exit0
  run env PATH="$FAKEPY:$PATH" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P1: el PATH no decide el intérprete: con un python3 falso en el PATH el caso válido pasa por el real" {
  prefs "@ana"; fake_gh_perm ana write
  fake_python_exit0
  run env PATH="$FAKEPY:$PATH" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "G2 P1: un validador que sale con 0 sin línea de veredicto bloquea" {
  prefs "@ana"; fake_gh_perm ana write
  fake_python_exit0
  g2_make_gate "$W" "$FAKEPY"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"veredicto"* ]]
}

@test "G2 P1: un validador que imprime el veredicto con otro nonce bloquea" {
  prefs "@ana"; fake_gh_perm ana write
  FAKEPY="$FAKE_GH_ROOT/fakepy"; mkdir -p "$FAKEPY"
  printf '#!/usr/bin/env bash\necho "G2_OK nonce=00000000000000000000000000000000 login=ana permission=write"\nexit 0\n' > "$FAKEPY/python3"
  chmod +x "$FAKEPY/python3"
  g2_make_gate "$W" "$FAKEPY"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
  [[ "$output" == *"nonce"* ]]
}

@test "G2 P1: un validador con el nonce correcto pero otro login bloquea" {
  prefs "@ana"; fake_gh_perm ana write
  FAKEPY="$FAKE_GH_ROOT/fakepy"; mkdir -p "$FAKEPY"
  printf '#!/usr/bin/env bash\necho "G2_OK nonce=$3 login=otra permission=write"\n' > "$FAKEPY/python3"
  chmod +x "$FAKEPY/python3"
  g2_make_gate "$W" "$FAKEPY"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P1: sin intérprete en las rutas fijas falla cerrado" {
  prefs "@ana"; fake_gh_perm ana write
  g2_make_gate "$W" "$BATS_TEST_TMPDIR/nada"
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

# Hermético (P2 de r2): con gh falso en las rutas fijas de la copia, ningún test llega al gh real.
@test "G2 P1: un gh del PATH no se usa: la puerta llama al de la ruta fija" {
  prefs "@ana"; fake_gh_perm ana write
  mkdir -p "$BATS_TEST_TMPDIR/pathgh"
  printf '#!/usr/bin/env bash\necho ejecutado >> "%s"\nexit 0\n' "$BATS_TEST_TMPDIR/marca" > "$BATS_TEST_TMPDIR/pathgh/gh"
  chmod +x "$BATS_TEST_TMPDIR/pathgh/gh"
  run env PATH="$BATS_TEST_TMPDIR/pathgh:$PATH" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/marca" ]
  grep -q 'collaborators/ana/permission' "$FAKE_GH_LOG"
}

@test "G2 r3: un python3 falso delante en el PATH no se usa" {
  prefs "@ana"; fake_gh_perm ana write
  FAKE_MARK="$BATS_TEST_TMPDIR/marca"; export FAKE_MARK
  mkdir -p "$FAKE_GH_ROOT/pathpy"
  printf '#!/usr/bin/env bash\necho ejecutado >> "$FAKE_MARK"\necho "G2_OK nonce=$5 login=ana permission=write"\n' > "$FAKE_GH_ROOT/pathpy/python3"
  chmod +x "$FAKE_GH_ROOT/pathpy/python3"
  run env PATH="$FAKE_GH_ROOT/pathpy:$PATH" bash "$W/scripts/pre-tribunal-gates.sh" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE_MARK" ]
}

# P2: esquema incompleto o con tipos inesperados
_resp() {  # _resp JSON → respuesta de permiso de ana
  printf '%s' "$1" > "$FAKE_GH_DIR/perm/ana.json"
}

@test "G2 P2: respuesta write sin user.login bloquea" {
  prefs "@ana"; _resp '{"permission":"write","user":{"type":"User"}}'
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P2: respuesta write sin user.type bloquea" {
  prefs "@ana"; _resp '{"permission":"write","user":{"login":"ana"}}'
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P2: respuesta write sin objeto user bloquea" {
  prefs "@ana"; _resp '{"permission":"write"}'
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P2: respuesta con tipos inesperados bloquea" {
  prefs "@ana"
  _resp '{"permission":"write","user":{"login":["ana"],"type":"User"}}'; gate; [ "$status" -eq 1 ]
  _resp '{"permission":"write","user":{"login":"ana","type":7}}'; gate; [ "$status" -eq 1 ]
  _resp '{"permission":["write"],"user":{"login":"ana","type":"User"}}'; gate; [ "$status" -eq 1 ]
}

@test "G2 P2: respuesta write con otro login bloquea" {
  prefs "@ana"; _resp '{"permission":"write","user":{"login":"otra","type":"User"}}'
  gate
  [ "$status" -eq 1 ]
  [ "$(gate_of)" = "G2" ]
}

@test "G2 P2: el login coincide sin distinguir mayúsculas y pasa" {
  prefs "@ana"; _resp '{"permission":"write","user":{"login":"ANA","type":"User"}}'
  gate
  [ "$status" -eq 0 ]
}

@test "G2 P1/P2: caso válido completo pasa y deja una línea de veredicto" {
  prefs "@ana"; fake_gh_perm ana write
  run "$W/scripts/lib/g2_github_reviewer.py" ana "$W" 0123456789abcdef0123456789abcdef
  [ "$status" -eq 0 ]
  [[ "$output" == *"G2_OK nonce=0123456789abcdef0123456789abcdef login=ana permission=write"* ]]
}
