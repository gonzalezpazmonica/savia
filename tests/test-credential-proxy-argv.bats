#!/usr/bin/env bats
# Barrido 2026-11-27 (interpolación, fuera de clase): credential-proxy.sh
# metía el PAT en la línea de órdenes (sed, git clone, git -c, curl -H),
# visible en `ps` y en /proc/*/cmdline para cualquier usuario de la máquina.
# Estos tests usan git y curl falsos que registran su argv.

setup() {
  TMP="$BATS_TEST_TMPDIR"
  SCRIPT="$BATS_TEST_DIRNAME/../scripts/credential-proxy.sh"
  PAT="ghp_SECRETO1234567890abcdef"
  printf '%s\n' "$PAT" > "$TMP/pat"
  chmod 600 "$TMP/pat"
  mkdir -p "$TMP/bin"
  # git falso: registra argv y ejecuta el credential.helper como lo haría git
  cat > "$TMP/bin/git" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_LOG/git.argv"
helper=""
prev=""
for a in "$@"; do
  if [[ "$prev" == "-c" && "$a" == credential.helper=* ]]; then helper="${a#credential.helper=}"; fi
  prev="$a"
done
if [[ "$helper" == '!'* ]]; then
  printf 'protocol=https\nhost=github.com\n\n' | sh -c "${helper#!} get" >> "$FAKE_LOG/helper.out" 2>&1
fi
exit 0
EOF
  # curl falso: registra argv y lo que le llegue por stdin si usa --config -
  cat > "$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_LOG/curl.argv"
for a in "$@"; do
  if [[ "$a" == "-" ]]; then cat >> "$FAKE_LOG/curl.stdin"; fi
done
echo '{"ok":true}'
EOF
  chmod +x "$TMP/bin/git" "$TMP/bin/curl"
  export FAKE_LOG="$TMP"
  export GITHUB_PAT_FILE="$TMP/pat" AZDO_PAT_FILE="$TMP/pat"
  export CREDENTIAL_PROXY_LOG="$TMP/audit.jsonl"
  export PATH="$TMP/bin:$PATH"
  B64=$(printf ':%s' "$PAT" | base64 -w0)
}

@test "git-push: el PAT no va en el argv de git" {
  run bash "$SCRIPT" git-push origin agent/x
  [ "$status" -eq 0 ]
  ! grep -qF "$PAT" "$TMP/git.argv"
}

@test "git-push: el credential helper entrega el PAT a git" {
  run bash "$SCRIPT" git-push origin agent/x
  [ "$status" -eq 0 ]
  grep -qxF "password=$PAT" "$TMP/helper.out"
}

@test "git-clone: el PAT no va en el argv de git ni en la URL" {
  run bash "$SCRIPT" git-clone https://github.com/o/r.git "$TMP/dest"
  [ "$status" -eq 0 ]
  ! grep -qF "$PAT" "$TMP/git.argv"
  grep -qxF "password=$PAT" "$TMP/helper.out"
}

@test "api-call azdo: ni el PAT ni su base64 van en el argv de curl" {
  run bash "$SCRIPT" api-call azdo https://dev.azure.com/o/_apis/projects GET
  [ "$status" -eq 0 ]
  ! grep -qF "$PAT" "$TMP/curl.argv"
  ! grep -qF "$B64" "$TMP/curl.argv"
  ! grep -qF "$(printf '%s' "$PAT" | base64 -w0)" "$TMP/curl.argv"
}

@test "api-call azdo: la cabecera Basic es base64 de ':PAT'" {
  run bash "$SCRIPT" api-call azdo https://dev.azure.com/o/_apis/projects GET
  [ "$status" -eq 0 ]
  grep -qF "Authorization: Basic $B64" "$TMP/curl.stdin"
}
