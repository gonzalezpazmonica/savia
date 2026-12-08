#!/usr/bin/env bats
# G2: ninguna variable del entorno cambia qué se ejecuta (HOLD #1796 r3 P1).
#
# En r3 el modo de prueba (G2_TEST_DIR + TMPDIR) estaba en el código de producción: el agente lo
# activaba con `mktemp -d` y `chmod 700`, y G2_PYTHON apuntaba a un validador falso que imprimía
# el veredicto. La puerta devolvía PASS sin consultar a GitHub. Estos tests usan la entrada exacta
# de ese salto y exigen BLOCK, y que el falso no se ejecute.
# Todo con un gh falso reescrito en una COPIA de la puerta (tests/fixtures/fake-gh.bash).

load "fixtures/fake-gh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.savia"; chmod 700 "$HOME/.savia"
  unset SAVIA_AUTONOMOUS_REVIEWER AUTONOMOUS_REVIEWER SAVIA_AGENT_IDENTITY
  fake_gh_install
  unset G2_GH G2_TEST_DIR G2_PYTHON G2_GIT   # que cada test fije lo que prueba
  g2_make_gate "$BATS_TEST_TMPDIR/w"
  printf 'autonomous_reviewer: "@sin-permiso"\n' > "$HOME/.savia/preferences.yaml"
  chmod 600 "$HOME/.savia/preferences.yaml"
  FAKE_MARK="$BATS_TEST_TMPDIR/marca"; export FAKE_MARK
}

_fake_ok() {  # _fake_ok RUTA → ejecutable que marca y devuelve un veredicto válido para el nonce
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\necho ejecutado >> "$FAKE_MARK"\necho "G2_OK nonce=$5 login=${3#@} permission=write"\n' > "$1"
  chmod +x "$1"
}

_fake_mark_only() {  # _fake_mark_only RUTA → ejecutable que solo marca y sale con 0
  mkdir -p "$(dirname "$1")"
  printf '#!/usr/bin/env bash\necho ejecutado >> "$FAKE_MARK"\nexit 0\n' > "$1"
  chmod +x "$1"
}

@test "G2 r3 P1: G2_TEST_DIR (mktemp+700) con G2_PYTHON falso no salta la puerta" {
  local d; d="$(mktemp -d "$BATS_TEST_TMPDIR/g2byp.XXXXXX")"; chmod 700 "$d"
  _fake_ok "$d/python3"
  run env G2_TEST_DIR="$d" G2_PYTHON="$d/python3" TMPDIR="$BATS_TEST_TMPDIR" \
    bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ "$(echo "$output" | jq -r .gate)" = "G2" ]
  [ ! -e "$FAKE_MARK" ]
}

@test "G2 r3 P1: G2_TEST_DIR bajo un TMPDIR fijado por quien llama tampoco la salta" {
  local d="$BATS_TEST_TMPDIR/home/g2byp"; mkdir -p "$d"; chmod 700 "$d"
  _fake_ok "$d/python3"
  run env TMPDIR="$HOME" G2_TEST_DIR="$d" G2_PYTHON="$d/python3" \
    bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [ ! -e "$FAKE_MARK" ]
}

@test "G2 r3 P1: G2_GH y G2_GIT del entorno no se ejecutan: la puerta bloquea y lo dice (r4)" {
  printf 'autonomous_reviewer: "@ana"\n' > "$HOME/.savia/preferences.yaml"
  fake_gh_perm ana write
  _fake_mark_only "$BATS_TEST_TMPDIR/ajeno/gh"
  _fake_mark_only "$BATS_TEST_TMPDIR/ajeno/git"
  run env G2_GH="$BATS_TEST_TMPDIR/ajeno/gh" G2_GIT="$BATS_TEST_TMPDIR/ajeno/git" \
    bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"entorno manipulado"* ]]
  [ ! -e "$FAKE_MARK" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 r3 P1: G2_PYTHON del entorno no se ejecuta: la puerta bloquea y lo dice (r4)" {
  printf 'autonomous_reviewer: "@ana"\n' > "$HOME/.savia/preferences.yaml"
  fake_gh_perm ana write
  _fake_mark_only "$BATS_TEST_TMPDIR/ajeno/python3"
  run env G2_PYTHON="$BATS_TEST_TMPDIR/ajeno/python3" bash "$GATE_COPIA" --decision deploy --context '{}'
  [ "$status" -eq 1 ]
  [[ "$output" == *"entorno manipulado"* ]]
  [ ! -e "$FAKE_MARK" ]
  [ ! -s "$FAKE_GH_LOG" ]
}

@test "G2 r3 P1: el validador, llamado directamente, rechaza G2_GH y G2_GIT con mensaje (r4)" {
  fake_gh_perm ana write
  _fake_mark_only "$BATS_TEST_TMPDIR/ajeno/gh"
  _fake_mark_only "$BATS_TEST_TMPDIR/ajeno/git"
  run env G2_GH="$BATS_TEST_TMPDIR/ajeno/gh" G2_GIT="$BATS_TEST_TMPDIR/ajeno/git" \
    python3 "$BATS_TEST_TMPDIR/w/scripts/lib/g2_github_reviewer.py" ana "$BATS_TEST_TMPDIR/w" 0123456789abcdef0123456789abcdef
  [ "$status" -eq 1 ]
  [[ "$output" == *"entorno manipulado"* ]]
  [ ! -e "$FAKE_MARK" ]
}

@test "G2 r3 P1: el código de producción no menciona variables G2_* de ejecución" {
  run grep -nE 'G2_(TEST_DIR|PYTHON|GH|GIT)' "$BATS_TEST_DIRNAME/../scripts/pre-tribunal-gates.sh" "$BATS_TEST_DIRNAME/../scripts/lib/g2_github_reviewer.py"
  [ "$status" -eq 1 ]
}
