#!/usr/bin/env bats
# Auditoría Codex 2026-12-11 (P1): probe-devops.sh pasaba el PAT en base64
# como cabecera en argv de curl (visible en la lista de procesos).

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT="$ROOT_DIR/scripts/probe-devops.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.azure" "$BATS_TEST_TMPDIR/bin"
  export LOG_DIR="$BATS_TEST_TMPDIR"
  cat > "$BATS_TEST_TMPDIR/bin/curl" <<'C'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOG_DIR/curl.args"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -K) cat >> "$LOG_DIR/curl.stdin"; shift 2 ;;
    *) shift ;;
  esac
done
printf '200'
C
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  : > "$LOG_DIR/curl.args"; : > "$LOG_DIR/curl.stdin"
  printf 'pat-de-prueba-7c1e' > "$HOME/.azure/pat"
  printf '{"pat_file":"pat","org":"o","project":"p"}' > "$BATS_TEST_TMPDIR/c.json"
}

@test "Rule 1: probe-devops no pone el PAT (ni su base64) en argv de curl" {
  run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash "$SCRIPT" "$BATS_TEST_TMPDIR/c.json"
  [ "$status" -eq 0 ]
  b64="$(printf ':%s' 'pat-de-prueba-7c1e' | base64 -w0)"
  [ -s "$LOG_DIR/curl.args" ]
  run grep -F "$b64" "$LOG_DIR/curl.args"
  [ "$status" -ne 0 ]
  run grep -F "Authorization" "$LOG_DIR/curl.args"
  [ "$status" -ne 0 ]
  grep -qF "Authorization: Basic $b64" "$LOG_DIR/curl.stdin"
}
