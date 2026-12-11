#!/usr/bin/env bats
# BATS: auditoría externa (Codex, bc04e00) — path-redact.sh y git-history-secret-remediate.sh
# SCRIPT: scripts/path-redact.sh, scripts/git-history-secret-remediate.sh
# Safety: tests use BATS run/status guards; target scripts have set -uo pipefail
# Reproducciones en repo git sintético bajo TMPDIR de BATS, nunca en el repo real.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PATH_REDACT="$REPO_ROOT/scripts/path-redact.sh"
  REMEDIATE="$REPO_ROOT/scripts/git-history-secret-remediate.sh"
  WORK="$(mktemp -d "${BATS_TMPDIR:-/tmp}/pr-esc.XXXXXX")"
}

teardown() {
  [[ -n "${WORK:-}" && -d "$WORK" ]] && command rm -rf -- "$WORK"
}

@test "path-redact: ruta con %2F codificado se redacta" {
  run bash -c "printf '%s' '%2Fhome%2Falice%2Fprivate' | HOME=/home/alice bash '$PATH_REDACT'"
  [ "$status" -eq 0 ]
  [[ "$output" != *alice* ]]
}

@test "path-redact: %2f en minúscula también se redacta" {
  run bash -c "printf '%s' '%2fhome%2falice%2fprivate' | HOME=/home/alice bash '$PATH_REDACT'"
  [ "$status" -eq 0 ]
  [[ "$output" != *alice* ]]
}

@test "path-redact: ruta Windows con otro usuario (barra invertida)" {
  run bash -c "printf '%s' 'C:\\Users\\bob\\private' | HOME=/home/alice bash '$PATH_REDACT'"
  [ "$status" -eq 0 ]
  [[ "$output" != *bob* ]]
}

@test "path-redact: ruta Windows con otro usuario (barra normal)" {
  run bash -c "printf '%s' 'C:/Users/bob/private' | HOME=/home/alice bash '$PATH_REDACT'"
  [ "$status" -eq 0 ]
  [[ "$output" != *bob* ]]
}

@test "path-redact --check: ruta Windows de otro usuario se detecta" {
  printf 'C:\\Users\\bob\\private\n' > "$WORK/f.txt"
  run env HOME=/home/alice bash "$PATH_REDACT" --check "$WORK/f.txt"
  [ "$status" -eq 1 ]
}

@test "path-redact --check: ruta codificada se detecta" {
  printf '%%2Fhome%%2Falice%%2Fprivate\n' > "$WORK/f.txt"
  run env HOME=/home/alice bash "$PATH_REDACT" --check "$WORK/f.txt"
  [ "$status" -eq 1 ]
}

@test "path-redact --check: error de grep (rc 2) no sale 0" {
  mkdir -p "$WORK/bin"
  printf '#!/usr/bin/env bash\nexit 2\n' > "$WORK/bin/grep"
  chmod +x "$WORK/bin/grep"
  printf '/home/alice/secret\n' > "$WORK/f.txt"
  run env HOME=/home/alice PATH="$WORK/bin:$PATH" bash "$PATH_REDACT" --check "$WORK/f.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *ERROR* ]]
}

@test "path-redact --check: fichero limpio sigue saliendo 0" {
  printf 'nada que ver\n' > "$WORK/f.txt"
  run env HOME=/home/alice bash "$PATH_REDACT" --check "$WORK/f.txt"
  [ "$status" -eq 0 ]
}

# Ejecuta la línea generada «git filter-repo --path ...» con un git simulado
# y devuelve lo que ve ese git; PWNED en stderr implica inyección.
_run_generated_line() {
  local line="$1" out
  out="$(bash -c 'git() { printf "ARG<%s>\n" "$@"; }; '"$line" 2>"$WORK/stderr")"
  printf '%s\n' "$out"
}

@test "remediate: --file con comillas no inyecta en la orden sugerida" {
  git init -q "$WORK/repo"
  evil='x"; printf PWNED >&2; #'
  run bash -c "cd '$WORK/repo' && bash '$REMEDIATE' --file \"\$1\"" _ "$evil"
  [ "$status" -eq 0 ]
  line="$(printf '%s\n' "$output" | grep -m1 'git filter-repo --path')"
  [ -n "$line" ]
  _run_generated_line "$line" > "$WORK/out"
  if grep -q PWNED "$WORK/stderr"; then false; fi
  grep -qF "$evil" "$WORK/out"
}

@test "remediate --bfg: --file con comillas no inyecta" {
  git init -q "$WORK/repo"
  evil='x"; printf PWNED >&2; #'
  run bash -c "cd '$WORK/repo' && bash '$REMEDIATE' --bfg --file \"/a/\$1\"" _ "$evil"
  [ "$status" -eq 0 ]
  line="$(printf '%s\n' "$output" | grep -m1 'bfg.jar --delete-files')"
  [ -n "$line" ]
  out="$(bash -c 'java() { printf "ARG<%s>\n" "$@"; }; '"$line" 2>"$WORK/stderr")"
  if grep -q PWNED "$WORK/stderr"; then false; fi
}

@test "remediate: --commit no hexadecimal se rechaza" {
  git init -q "$WORK/repo"
  run bash -c "cd '$WORK/repo' && bash '$REMEDIATE' --commit 'abc\"; id #'"
  [ "$status" -ne 0 ]
}
