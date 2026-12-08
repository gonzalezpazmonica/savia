#!/usr/bin/env bats
# Check 10 de scripts/confidentiality-scan.sh: una ruta /home/<usuario-real>/ en un fichero versionado
# publica el nombre de usuario de la operadora. El usuario real sale del entorno (SAVIA_HOME_USER o,
# en su defecto, `id -un`); no se escribe en el repo. Los ejemplos genéricos (/home/runner, /home/user,
# /home/<usuario>) no fallan.

REPO="$BATS_TEST_DIRNAME/.."
SCRIPT="scripts/confidentiality-scan.sh"
REAL="zorbax-operadora"

setup() {
  T="$BATS_TEST_TMPDIR"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  R="$T/s"; mkdir -p "$R/scripts" "$R/.claude/hooks/lib"
  cp "$REPO/$SCRIPT" "$R/scripts/"
  cp "$REPO/.claude/hooks/lib/gate-result.sh" "$R/.claude/hooks/lib/"
  printf '#!/usr/bin/env bash\necho termino-vetado-xyz\n' > "$R/scripts/generate-blocklist.sh"
  git init -q -b main "$R"; G add -A; G commit -qm base
}

G() { git -C "$R" -c commit.gpgsign=false "$@"; }

scan_line() {
  G reset -q
  printf '%s\n' "$1" > "$R/doc.md"; G add -f -- doc.md
  SAVIA_HOME_USER="$REAL" run bash "$R/scripts/confidentiality-scan.sh" --staged
}

@test "ruta con el usuario real (/home/<real>/.savia/x) falla" {
  scan_line "ver /home/$REAL/.savia/session-handoff.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Home path"* ]]
  [[ "$output" == *'"result":"findings"'* ]]
}

@test "ruta con el usuario real sin barra final (/home/<real>) falla" {
  scan_line "export HOME=/home/$REAL"
  [ "$status" -eq 1 ]
}

@test "negativo: /home/runner, /home/user y /home/<usuario> no fallan" {
  local s
  for s in 'cd /home/runner/work/x' 'ls /home/user/.claude' 'ver /home/<usuario>/.savia/x' 'ver ~/.savia/x'; do
    scan_line "$s"
    [ "$status" -eq 0 ] || { echo "falso positivo: $s" >&2; echo "$output" >&2; return 1; }
  done
}

@test "negativo: otro usuario que solo comparte prefijo no falla" {
  scan_line "ver /home/${REAL}-otro/x y /home/x${REAL}/y"
  [ "$status" -eq 0 ]
}

@test "usuario real genérico (root, runner) no activa el check" {
  G reset -q
  printf '%s\n' 'ver /home/runner/x' > "$R/doc.md"; G add -f -- doc.md
  SAVIA_HOME_USER=runner run bash "$R/scripts/confidentiality-scan.sh" --staged
  [ "$status" -eq 0 ]
}
