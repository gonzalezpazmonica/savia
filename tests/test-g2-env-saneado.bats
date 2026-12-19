#!/usr/bin/env bats
# G2: git y gh corren con un entorno construido, y el repositorio está anclado (HOLD #1796 r3-r2 P1).
#
# La revisora reprodujo que GIT_CONFIG_*, GIT_DIR o un HOME con insteadOf cambiaban el remoto que
# G2 leía (y con él el repositorio donde «la revisora tiene write»), y la puerta daba PASS.
# Todas las entradas deben dar BLOCK con un mensaje, y el gh falso solo puede ver el repositorio
# anclado (org-test/repo-test en la copia de prueba; tests/fixtures/fake-gh.bash).

load "fixtures/fake-gh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.savia"; chmod 700 "$HOME/.savia"
  unset SAVIA_AUTONOMOUS_REVIEWER AUTONOMOUS_REVIEWER SAVIA_AGENT_IDENTITY
  fake_gh_install
  g2_make_gate "$BATS_TEST_TMPDIR/w"
  printf 'autonomous_reviewer: "@ana"\n' > "$HOME/.savia/preferences.yaml"
  chmod 600 "$HOME/.savia/preferences.yaml"
  fake_gh_perm ana write
}

_solo_ancla() {  # todo lo que gh vio de repos/ es el repositorio anclado
  ! grep 'repos/' "$FAKE_GH_LOG" | grep -vq 'repos/org-test/repo-test/'
}

@test "control: entorno limpio da PASS y gh solo ve org-test/repo-test" {
  run bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
  grep -q 'repos/org-test/repo-test/collaborators/ana/permission' "$FAKE_GH_LOG"
  _solo_ancla
}

@test "GIT_CONFIG_COUNT con insteadOf: BLOCK con mensaje, gh no ve otro repositorio" {
  run env GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0=url.https://github.com/cuenta-agente/repo-propio.git.insteadOf \
    GIT_CONFIG_VALUE_0=https://github.com/org-test/repo-test.git \
    bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *BLOCK* ]]
  [[ "$output" == *"entorno manipulado"* ]]
  _solo_ancla
}

@test "GIT_DIR de otro repositorio: BLOCK con mensaje, gh no ve otro repositorio" {
  local o="$BATS_TEST_TMPDIR/otro"
  git init -q "$o"; git -C "$o" remote add origin https://github.com/cuenta-agente/repo-propio.git
  run env GIT_DIR="$o/.git" bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *BLOCK* ]]
  [[ "$output" == *"entorno manipulado"* ]]
  _solo_ancla
}

@test "HOME con insteadOf global: BLOCK con mensaje, gh no ve otro repositorio" {
  printf '[url "https://github.com/cuenta-agente/repo-propio.git"]\n\tinsteadOf = https://github.com/org-test/repo-test.git\n' > "$HOME/.gitconfig"
  run bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *BLOCK* ]]
  [[ "$output" == *"entorno manipulado"* ]]
  _solo_ancla
}

@test "GIT_CONFIG_GLOBAL del llamante con insteadOf: BLOCK" {
  printf '[url "https://github.com/cuenta-agente/repo-propio.git"]\n\tinsteadOf = https://github.com/org-test/repo-test.git\n' > "$BATS_TEST_TMPDIR/gc"
  run env GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gc" bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"entorno manipulado"* ]]
  _solo_ancla
}

@test "GH_TOKEN del llamante: BLOCK con mensaje" {
  run env GH_TOKEN=ghp_otra_cuenta bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *BLOCK* ]]
  [[ "$output" == *"entorno manipulado"* ]]
  [[ "$output" != *ghp_otra_cuenta* ]]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "GITHUB_TOKEN del llamante: BLOCK con mensaje" {
  run env GITHUB_TOKEN=ghp_otra_cuenta bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"entorno manipulado"* ]]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "GH_HOST del llamante: BLOCK con mensaje" {
  run env GH_HOST=ghe.example.invalid bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"entorno manipulado"* ]]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "GH_CONFIG_DIR no estándar: BLOCK; el estándar no molesta" {
  run env GH_CONFIG_DIR="$BATS_TEST_TMPDIR/gh-otro" bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"entorno manipulado"* ]]
  local std; std="$(getent passwd "$(id -u)" | cut -d: -f6)/.config/gh"
  run env GH_CONFIG_DIR="$std" bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "G2_PYTHON, G2_GH y G2_GIT: BLOCK con mensaje, ya no se ignoran en silencio" {
  for v in G2_PYTHON G2_GH G2_GIT G2_TEST_DIR; do
    run env "$v=/bin/true" bash "$GATE_COPIA" --decision deploy --context '{}'
    [ "$status" -ne 0 ]
    [[ "$output" == *"entorno manipulado"* ]]
    [[ "$output" == *"$v"* ]]
  done
}

@test "origin distinto del ancla: BLOCK y gh no se invoca" {
  git -C "$BATS_TEST_TMPDIR/w" remote set-url origin https://github.com/cuenta-agente/repo-propio.git
  run bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -ne 0 ]
  [[ "$output" == *"repositorio ancla"* ]]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "variables benignas de git (GIT_EDITOR) no bloquean" {
  run env GIT_EDITOR=true bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
}

@test "gh recibe un entorno construido: sin variables del llamante" {
  # El gh falso vuelca su entorno; solo puede haber PATH, HOME, LANG/LC_ALL y las fijas de G2.
  sed -i '2a env | cut -d= -f1 | sort > "$FAKE_GH_DIR/envnames"' "$FAKE_GH_BIN/gh"
  run env SECRETO_LLAMANTE=1 FOO=bar bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 0 ]
  [ -s "$FAKE_GH_DIR/envnames" ]
  if grep -qxE 'SECRETO_LLAMANTE|FOO|SAVIA_AGENT_IDENTITY' "$FAKE_GH_DIR/envnames"; then false; fi
  grep -qx PATH "$FAKE_GH_DIR/envnames"
}
