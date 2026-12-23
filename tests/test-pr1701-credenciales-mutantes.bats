#!/usr/bin/env bats
# Auditoría de mutación de #1701 (98e7a217c) en credential-proxy.sh y
# sovereignty-decide.sh. Cada test mata al menos un mutante que sobrevivía a
# test-credential-proxy-argv.bats y test-sovereignty-decide-injection.bats.
# Tabla mutante -> test: docs/evidence/mutacion/pr1701-credenciales.md

setup() {
  TMP="$BATS_TEST_TMPDIR"
  ROOT="$BATS_TEST_DIRNAME/.."
  CP="$ROOT/scripts/credential-proxy.sh"
  SD="$ROOT/scripts/sovereignty-decide.sh"
  PAT="ghp_SECRETO1234567890abcdef"
  printf '%s\n' "$PAT" > "$TMP/pat"
  chmod 600 "$TMP/pat"
  export GITHUB_PAT_FILE="$TMP/pat" AZDO_PAT_FILE="$TMP/pat"
  export CREDENTIAL_PROXY_LOG="$TMP/audit.jsonl"
  export FAKE_LOG="$TMP"
  P="$TMP/PWNED"
}

# git falso que imita la lista de credential helpers de git: el helper de la
# configuración de la persona (FAKE_USER_HELPER) va primero, un valor vacío
# vacía la lista y, tras una operación correcta, git llama a «store» en todos
# los helpers que quedan con la credencial obtenida.
fake_git_helpers() {
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/git" <<'EOF'
#!/usr/bin/env bash
helpers=()
[[ -n "${FAKE_USER_HELPER:-}" ]] && helpers+=("$FAKE_USER_HELPER")
prev=""
for a in "$@"; do
  if [[ "$prev" == "-c" && "$a" == credential.helper=* ]]; then
    v="${a#credential.helper=}"
    if [[ -z "$v" ]]; then helpers=(); else helpers+=("$v"); fi
  fi
  prev="$a"
done
cred=""
for h in "${helpers[@]}"; do
  out=$(printf 'protocol=https\nhost=github.com\n\n' | sh -c "${h#!} get" 2>/dev/null)
  if grep -q '^password=' <<<"$out"; then cred="$out"; break; fi
done
for h in "${helpers[@]}"; do
  printf 'protocol=https\nhost=github.com\n%s\n\n' "$cred" | sh -c "${h#!} store" >/dev/null 2>&1
done
exit 0
EOF
  chmod +x "$TMP/bin/git"
  # helper de la persona: guarda en claro lo que le llegue (como credential-store)
  export FAKE_USER_HELPER="!f() { cat >> '$TMP/stored'; }; f"
  export PATH="$TMP/bin:$PATH"
}

# ── credential-proxy.sh ────────────────────────────────────────────────────

@test "git-push: el PAT no llega al helper de credenciales de la persona (store)" {
  fake_git_helpers
  run bash "$CP" git-push origin agent/x
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/stored" ] || ! grep -qF "$PAT" "$TMP/stored"
}

@test "git-clone: el PAT no llega al helper de credenciales de la persona (store)" {
  fake_git_helpers
  run bash "$CP" git-clone https://github.com/o/r.git "$TMP/dest"
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/stored" ] || ! grep -qF "$PAT" "$TMP/stored"
}

@test "git-clone: el PAT no aparece en el argv de git (ni en la URL)" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "$FAKE_LOG/git.argv"\n' > "$TMP/bin/git"
  chmod +x "$TMP/bin/git"
  PATH="$TMP/bin:$PATH" run bash "$CP" git-clone https://github.com/o/r.git "$TMP/dest"
  [ "$status" -eq 0 ]
  run grep -cF "$PAT" "$TMP/git.argv"
  [ "$output" = 0 ]
  [ "$(tail -n 2 "$TMP/git.argv" | head -n 1)" = "https://github.com/o/r.git" ]
}

@test "api-call azdo: ni el PAT ni base64(':PAT') aparecen en el argv de curl" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "$FAKE_LOG/curl.argv"\ncat >/dev/null\n' > "$TMP/bin/curl"
  chmod +x "$TMP/bin/curl"
  PATH="$TMP/bin:$PATH" run bash "$CP" api-call azdo https://dev.azure.com/o/_apis/projects GET
  [ "$status" -eq 0 ]
  run grep -cF -e "$PAT" -e "$(printf ':%s' "$PAT" | base64 -w0)" "$TMP/curl.argv"
  [ "$output" = 0 ]
}

@test "git-clone: una URL que empieza por - no se toma como opción (--upload-pack)" {
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  git init -q --bare "$TMP/src.git"
  run bash "$CP" git-clone "--upload-pack=touch $P;" "file://$TMP/src.git"
  [ "$status" -ne 0 ]
  [ ! -e "$P" ]
}

@test "api-call azdo: el endpoint va tras -- en el argv de curl" {
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_LOG/curl.argv"
cat >/dev/null
EOF
  chmod +x "$TMP/bin/curl"
  url="https://dev.azure.com/o/_apis/projects"
  PATH="$TMP/bin:$PATH" run bash "$CP" api-call azdo "$url" GET
  [ "$status" -eq 0 ]
  [ "$(tail -n 2 "$TMP/curl.argv" | head -n 1)" = "--" ]
  [ "$(tail -n 1 "$TMP/curl.argv")" = "$url" ]
}

@test "api-call azdo: un endpoint que empieza por - se rechaza sin llamar a curl" {
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" >> "$FAKE_LOG/curl.argv"\ncat >/dev/null\n' > "$TMP/bin/curl"
  chmod +x "$TMP/bin/curl"
  PATH="$TMP/bin:$PATH" run bash "$CP" api-call azdo "-o$TMP/salida" GET
  [ "$status" -ne 0 ]
  [[ "$output" == *"endpoint rechazado"* ]]
  [ ! -e "$TMP/curl.argv" ]
}

@test "api-call azdo: curl real envía Basic base64(':PAT') en una línea con un PAT de 84 caracteres" {
  long=$(printf 'A%.0s' {1..84})
  printf '%s\n' "$long" > "$TMP/pat"
  python3 - "$TMP" <<'PY' &
import http.server, sys
d = sys.argv[1]
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        open(d + "/auth", "w").write(self.headers.get("Authorization", "<none>"))
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"ok":true}')
    def log_message(self, *a): pass
s = http.server.HTTPServer(("127.0.0.1", 0), H)
open(d + "/port.tmp", "w").write(str(s.server_address[1]))
import os; os.rename(d + "/port.tmp", d + "/port")
s.timeout = 15
s.handle_request()
PY
  for _ in $(seq 50); do [ -s "$TMP/port" ] && break; sleep 0.1; done
  port=$(cat "$TMP/port")
  # El proxy solo admite https en hosts autorizados. Este envoltorio cambia el
  # destino ya validado por el servidor local y ejecuta el curl real, que lee
  # la cabecera de --config como en producción.
  mkdir -p "$TMP/bin"
  cat > "$TMP/bin/curl" <<EOF
#!/usr/bin/env bash
args=("\$@")
args[\$((\$# - 1))]="http://127.0.0.1:$port/_apis/projects"
exec $(command -v curl) --noproxy '*' "\${args[@]}"
EOF
  chmod +x "$TMP/bin/curl"
  PATH="$TMP/bin:$PATH" run bash "$CP" api-call azdo "https://dev.azure.com/o/_apis/projects" GET
  wait
  [ "$status" -eq 0 ]
  [ "$(cat "$TMP/auth")" = "Basic $(printf ':%s' "$long" | base64 -w0)" ]
}

# ── sovereignty-decide.sh ──────────────────────────────────────────────────

sd_repo() {
  export CLAUDE_PROJECT_DIR="$TMP/${1:-repo}"
  mkdir -p "$CLAUDE_PROJECT_DIR/config"
  cp "$ROOT/config/sovereignty-thresholds.yaml" "$CLAUDE_PROJECT_DIR/config/"
}

@test "ruta del proyecto con comillas no ejecuta Python y la política se lee" {
  sd_repo "r')+__import__('os').system('touch PWNED')+open('x"
  cd "$TMP"
  run bash "$SD" --dest n4 <<<'{"label":"confidential","confidence":0.85,"deterministic_matches":[]}'
  [ ! -e "$TMP/PWNED" ]
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = confidential_high_confidence ]
}

@test "frontera: confianza igual al umbral bloquea (0.90) o avisa (0.70) en n1" {
  sd_repo
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.90,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = confidential_high_confidence ]
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.70,"deterministic_matches":[]}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .action <<<"$output")" = WARN ]
}

@test "confianza NaN con label confidential falla cerrado (esquema inválido)" {
  sd_repo
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":"nan","deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
  [ "$(jq -r .reason <<<"$output")" = invalid_classifier_output ]
}

@test "python3 roto (rc distinto de 0/1) en la comparación falla cerrado" {
  sd_repo
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\nexit 3\n' > "$TMP/bin/python3"
  chmod +x "$TMP/bin/python3"
  PATH="$TMP/bin:$PATH" run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.5,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .action <<<"$output")" = BLOCK ]
}

@test "umbral confidential_block_below no numérico falla cerrado aunque warn_above sea válido" {
  sd_repo
  sed -i 's/confidential_block_below: 0.90/confidential_block_below: alto/' "$CLAUDE_PROJECT_DIR/config/sovereignty-thresholds.yaml"
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.95,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = invalid_confidence ]
}

@test "umbral warn_above no numérico falla cerrado (no ALLOW)" {
  sd_repo
  sed -i 's/warn_above: 0.70/warn_above: medio/' "$CLAUDE_PROJECT_DIR/config/sovereignty-thresholds.yaml"
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.5,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = invalid_confidence ]
}

@test "hard_block_rules se comparan como texto literal, no como regex" {
  sd_repo
  printf 'hard_block_rules:\n  - a.b\n' >> "$CLAUDE_PROJECT_DIR/config/sovereignty-thresholds.yaml"
  run bash "$SD" --dest n1 <<<'{"label":"public","confidence":0.1,"deterministic_matches":["axb"]}'
  [ "$status" -eq 0 ]
  [ "$(jq -r .hard_block <<<"$output")" = false ]
}

@test "una hard_block_rule que empieza por - bloquea (no se toma como opción de grep)" {
  sd_repo
  printf 'hard_block_rules:\n  - "-x"\n' >> "$CLAUDE_PROJECT_DIR/config/sovereignty-thresholds.yaml"
  run bash "$SD" --dest n1 <<<'{"label":"public","confidence":0.1,"deterministic_matches":["-x"]}'
  [ "$status" -eq 1 ]
  [ "$(jq -r .reason <<<"$output")" = hard_block_deterministic ]
}

@test "salida: confidence es número y hard_block es booleano" {
  sd_repo
  run bash "$SD" --dest n1 <<<'{"label":"confidential","confidence":0.95,"deterministic_matches":["github_token"]}'
  [ "$status" -eq 1 ]
  jq -e '(.confidence | type) == "number" and (.hard_block | type) == "boolean" and .hard_block == true' <<<"$output"
}

@test "si jq falla al emitir la salida, falla cerrado con BLOCK y rc 1" {
  sd_repo
  realjq=$(command -v jq)
  mkdir -p "$TMP/bin"
  printf '#!/bin/sh\n[ "$1" = -nc ] && exit 5\nexec %s "$@"\n' "$realjq" > "$TMP/bin/jq"
  chmod +x "$TMP/bin/jq"
  PATH="$TMP/bin:$PATH" run bash "$SD" --dest n1 <<<'{"label":"public","confidence":0.1,"deterministic_matches":[]}'
  [ "$status" -eq 1 ]
  [ "$(printf '%s' "$output" | "$realjq" -r .action)" = BLOCK ]
}
