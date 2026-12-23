#!/usr/bin/env bats
# Auditoría externa 2026-12-11 (credential-proxy / block-pat-file-write / env-scrub).
# Todo en directorio temporal; git y curl son falsos; sin red.

setup() {
  TMP="$BATS_TEST_TMPDIR"
  ROOT="$BATS_TEST_DIRNAME/.."
  PROXY="$ROOT/scripts/credential-proxy.sh"
  BLOCK="$ROOT/scripts/block-pat-file-write.sh"
  SCRUB="$ROOT/scripts/env-scrub.sh"
  PAT="ghp_SECRETO1234567890abcdef"
  printf '%s\n' "$PAT" > "$TMP/pat"
  mkdir -p "$TMP/bin"
  # git falso: ejecuta el credential.helper con el host que indique FAKE_HOST
  cat > "$TMP/bin/git" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG/git.calls"
helper=""
for a in "$@"; do [[ "$a" == credential.helper=* ]] && helper="${a#credential.helper=}"; done
if [[ "$helper" == '!'* ]]; then
  printf 'protocol=%s\nhost=%s\n\n' "${FAKE_PROTO:-https}" "${FAKE_HOST:-github.com}" \
    | sh -c "${helper#!} get" >> "$FAKE_LOG/helper.out" 2>&1
fi
exit 0
EOS
  cat > "$TMP/bin/curl" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_LOG/curl.argv"
cat >> "$FAKE_LOG/curl.stdin"
echo '{"ok":true}'
EOS
  chmod +x "$TMP/bin/git" "$TMP/bin/curl"
  : > "$TMP/helper.out"
  export FAKE_LOG="$TMP" GITHUB_PAT_FILE="$TMP/pat" AZDO_PAT_FILE="$TMP/pat"
  export CREDENTIAL_PROXY_LOG="$TMP/audit.jsonl" PATH="$TMP/bin:$PATH"
}

# ── P1: el proxy no entrega la credencial a hosts ajenos ──────────────────

@test "git-clone: URL de un host ajeno se rechaza y git no recibe el PAT" {
  run bash "$PROXY" git-clone https://attacker.example/x.git "$TMP/d"
  [ "$status" -ne 0 ]
  ! grep -qF "$PAT" "$TMP/helper.out"
}

@test "git-clone: http plano a github.com se rechaza" {
  run bash "$PROXY" git-clone http://github.com/o/r.git "$TMP/d"
  [ "$status" -ne 0 ]
  ! grep -qF "$PAT" "$TMP/helper.out"
}

@test "git-clone: github.com@atacante (userinfo) se rechaza" {
  run bash "$PROXY" git-clone https://github.com@attacker.example/x.git "$TMP/d"
  [ "$status" -ne 0 ]
  ! grep -qF "$PAT" "$TMP/helper.out"
}

@test "git-clone: github.com legítimo sigue entregando el PAT" {
  run bash "$PROXY" git-clone https://github.com/o/r.git "$TMP/d"
  [ "$status" -eq 0 ]
  grep -qxF "password=$PAT" "$TMP/helper.out"
}

@test "git-push: el helper no entrega el PAT si el remoto resuelve a un host ajeno" {
  FAKE_HOST=attacker.example run bash "$PROXY" git-push https://attacker.example/x.git main
  ! grep -qF "$PAT" "$TMP/helper.out"
}

@test "git-push: el helper no entrega el PAT por http aunque el host sea github.com" {
  FAKE_PROTO=http run bash "$PROXY" git-push origin main
  ! grep -qF "$PAT" "$TMP/helper.out"
}

@test "git-push: remoto github.com por https sigue recibiendo el PAT" {
  run bash "$PROXY" git-push origin main
  [ "$status" -eq 0 ]
  grep -qxF "password=$PAT" "$TMP/helper.out"
}

@test "api-call azdo: endpoint de host ajeno se rechaza y curl no se invoca" {
  run bash "$PROXY" api-call azdo https://attacker.example/_apis/x GET
  [ "$status" -ne 0 ]
  [ ! -s "$TMP/curl.stdin" ]
}

@test "api-call azdo: userinfo y http plano se rechazan" {
  run bash "$PROXY" api-call azdo https://dev.azure.com@attacker.example/x GET
  [ "$status" -ne 0 ]
  run bash "$PROXY" api-call azdo http://dev.azure.com/o/_apis/x GET
  [ "$status" -ne 0 ]
  [ ! -s "$TMP/curl.stdin" ]
}

@test "git-push: el helper normaliza mayúsculas del host (GitHub.com) y entrega el PAT" {
  FAKE_HOST=GitHub.com run bash "$PROXY" git-push origin main
  [ "$status" -eq 0 ]
  grep -qxF "password=$PAT" "$TMP/helper.out"
}

@test "git-clone: URL con puerto explícito se rechaza antes de empezar" {
  run bash "$PROXY" git-clone https://github.com:443/o/r.git "$TMP/d"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rechazada"* ]]
  [ ! -s "$TMP/git.calls" ]
}

@test "api-call azdo: endpoint con puerto explícito se rechaza y curl no se invoca" {
  run bash "$PROXY" api-call azdo https://dev.azure.com:443/o/_apis/x GET
  [ "$status" -ne 0 ]
  [ ! -s "$TMP/curl.stdin" ]
}

@test "api-call azdo: dev.azure.com legítimo sigue funcionando" {
  run bash "$PROXY" api-call azdo https://dev.azure.com/o/_apis/projects GET
  [ "$status" -eq 0 ]
  grep -q "Authorization: Basic" "$TMP/curl.stdin"
}

# ── P1: block-pat-file-write.sh con la entrada JSON del hook ──────────────

@test "block-pat: JSON por stdin con ruta PAT se bloquea (exit 2)" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"/tmp/devops-pat\"}}' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
}

@test "block-pat: JSON con filePath y path también se bloquea" {
  run bash -c "printf '%s' '{\"tool_input\":{\"filePath\":\"/tmp/devops-pat\"}}' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
  run bash -c "printf '%s' '{\"tool_input\":{\"path\":\"/tmp/devops-pat\"}}' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
}

@test "block-pat: JSON con ruta normal pasa" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"/tmp/README.md\"}}' | bash '$BLOCK'"
  [ "$status" -eq 0 ]
}

@test "block-pat: JSON malformado o sin ruta falla cerrado (exit 2)" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
  run bash -c "printf '%s' '{\"tool_input\":{}}' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
}

@test "block-pat: ruta plana por stdin sigue funcionando" {
  run bash -c "printf '%s' '/tmp/devops-pat' | bash '$BLOCK'"
  [ "$status" -eq 2 ]
  run bash -c "printf '%s' '/tmp/README.md' | bash '$BLOCK'"
  [ "$status" -eq 0 ]
}

# ── P2: env-scrub check con el scrubber apagado ──────────────────────────

@test "env-scrub check: con SAVIA_SCRUB_ENV apagado sigue detectando secretos en el comando" {
  run env -u SAVIA_SCRUB_ENV bash "$SCRUB" check 'export API_TOKEN=abc; curl https://x'
  [ "$status" -eq 2 ]
  run env SAVIA_SCRUB_ENV=0 bash "$SCRUB" check 'GH_PAT=x cmd'
  [ "$status" -eq 2 ]
}

@test "env-scrub check: apagado y comando inocuo sigue dando 0; run apagado no hace nada" {
  run env -u SAVIA_SCRUB_ENV bash "$SCRUB" check 'echo hola'
  [ "$status" -eq 0 ]
  run env -u SAVIA_SCRUB_ENV bash "$SCRUB" run echo visible
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
