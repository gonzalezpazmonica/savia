#!/usr/bin/env bats
# Vigilancia PQC dentro de ecosystem-watcher: grupo TLS 1.3 de los endpoints
# propios (configuración local gitignored) y versiones de rustls, aws-lc-rs y OpenSSL.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WATCH="$REPO_ROOT/.claude/skills/ecosystem-watcher/scripts/run-watch.sh"
  LIST="$REPO_ROOT/docs/rules/domain/ecosystem-watch-list.yaml"
  T="$(mktemp -d)"
  mkdir -p "$T/scripts" "$T/docs/rules/domain"
  printf 'repos: []\ndocs: []\n' > "$T/docs/rules/domain/ecosystem-watch-list.yaml"
  # comprobador falso: devuelve la clase según el puerto y registra la llamada
  cat > "$T/scripts/tls-security-check.sh" <<'EOS'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_CALLS"
case "$*" in
  *"--port 7001"*) echo "PQC_KEX: hibrido X25519MLKEM768"; exit 0 ;;
  *"--port 7002"*) echo "PQC_KEX: clasico X25519"; exit 0 ;;
  *) echo "PQC_KEX: no_determinado sin handshake"; exit 2 ;;
esac
EOS
  chmod +x "$T/scripts/tls-security-check.sh"
  export FAKE_CALLS="$T/calls.txt"
}

teardown() { [[ -n "${T:-}" ]] && find "$T" -delete; true; }

watch() { run env REPO_ROOT="$T" PQC_ENDPOINTS_FILE="$T/endpoints.txt" bash "$WATCH"; }
report() { ls "$T"/output/research-skills-update-*.md | head -1; }

@test "PQCW01: la lista de vigilancia incluye rustls, aws-lc-rs y OpenSSL" {
  grep -q '^  - github: rustls/rustls$' "$LIST"
  grep -q '^  - github: aws/aws-lc-rs$' "$LIST"
  grep -q '^  - github: openssl/openssl$' "$LIST"
}

@test "PQCW02: cada endpoint configurado se comprueba con --pqc-only y se clasifica" {
  printf '# comentario\nhost-a.invalid:7001\n\nhost-b.invalid:7002\nhost-c.invalid:7003\n' > "$T/endpoints.txt"
  watch
  [ "$status" -eq 0 ]
  grep -q -- '--host host-a.invalid --port 7001 --pqc-only' "$FAKE_CALLS"
  grep -q -- '--host host-b.invalid --port 7002 --pqc-only' "$FAKE_CALLS"
  r="$(report)"
  grep -q 'host-a.invalid:7001.*hibrido' "$r"
  grep -q 'host-b.invalid:7002.*clasico' "$r"
  grep -q 'host-c.invalid:7003.*no_determinado' "$r"
  [ "$(wc -l < "$FAKE_CALLS")" -eq 3 ]
}

@test "PQCW03: un endpoint sin puerto usa 443" {
  printf 'host-d.invalid\n' > "$T/endpoints.txt"
  watch
  grep -q -- '--host host-d.invalid --port 443 --pqc-only' "$FAKE_CALLS"
}

@test "PQCW04: sin fichero de endpoints el informe lo dice y no llama al comprobador" {
  watch
  [ "$status" -eq 0 ]
  grep -q 'sin endpoints configurados' "$(report)"
  [ ! -e "$FAKE_CALLS" ]
}

@test "PQCW05: un endpoint con formato inválido se omite y se anota" {
  printf 'a b;rm\nhost-a.invalid:7001\n' > "$T/endpoints.txt"
  watch
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$FAKE_CALLS")" -eq 1 ]
  grep -q 'omitido' "$(report)"
}

@test "PQCW06: el repo no versiona ninguna lista de endpoints propios" {
  run git -C "$REPO_ROOT" ls-files '*pqc-endpoints*'
  [ -z "$output" ]
  grep -q 'PQC_ENDPOINTS_FILE' "$WATCH"
}
