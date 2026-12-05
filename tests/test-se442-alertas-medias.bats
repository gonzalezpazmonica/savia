#!/usr/bin/env bats
# nightly: serial (recorre el repo real con check-pinned-installs.sh)
# Ref: docs/evidence/graduacion-s27/SE-442-triaje-alertas.md (alertas reales medias)
# Ref: docs/specs/SE-465-pinned-install-dependencies.spec.md (S1-S4)
# Un test por alerta de code scanning clasificada como real: reproduce el
# defecto en el árbol y pasa cuando el arreglo está aplicado.

ROOT="$BATS_TEST_DIRNAME/.."
CHECKER="$ROOT/scripts/check-pinned-installs.sh"
LIB="$ROOT/scripts/lib/verified-installer.sh"

setup_file() {
  # Una sola pasada del checker para todas las aserciones estructurales.
  export FINDINGS="$BATS_FILE_TMPDIR/findings.txt"
  bash "$CHECKER" --root "$ROOT" --no-exceptions > "$FINDINGS" 2>&1 || true
}

setup() {
  T="$(mktemp -d)"
}
teardown() { rm -rf "$T"; }

no_finding() { # ruta KIND
  ! grep -q "^$1:[0-9]*: $2:" "$FINDINGS"
}

# ------------------------------------------------------------- #71 (G1)
@test "#71 containment/Dockerfile.base fija la imagen base por digest" {
  no_finding containment/Dockerfile.base FROM_UNPINNED
  grep -Eq '^FROM node:22-alpine@sha256:[0-9a-f]{64}$' "$ROOT/containment/Dockerfile.base"
}

# -------------------------------------------------- #79, #81 (G4 a)
@test "#81 install.sh instala las dependencias de scripts/ con npm ci contra el lock" {
  no_finding install.sh NPM_INSTALL
  grep -q 'npm ci' "$ROOT/install.sh"
  git -C "$ROOT" ls-files --error-unmatch scripts/package-lock.json >/dev/null
}
@test "#79 .opencode/install.sh instala las dependencias de scripts/ con npm ci" {
  no_finding .opencode/install.sh NPM_INSTALL
  grep -q 'npm ci' "$ROOT/.opencode/install.sh"
}

# ------------------------------------------------- #80, #95 (G4 c)
@test "#80 install.sh instala OpenCode con versión exacta, la misma que opencode-install.sh" {
  no_finding install.sh NPM_G_UNPINNED
  v1="$(grep -E '^DEFAULT_V1=' "$ROOT/scripts/opencode-install.sh" | cut -d'"' -f2)"
  v2="$(grep -E '^DEFAULT_V2=' "$ROOT/scripts/opencode-install.sh" | cut -d'"' -f2)"
  grep -q "OC_NPM_VER=\"$v1\"" "$ROOT/install.sh"
  grep -q "OC_NPM_VER=\"$v2\"" "$ROOT/install.sh"
  grep -q "npm install -g opencode-ai@$v1" "$ROOT/install.sh"
  grep -q "npm install -g @opencode/cli@$v2" "$ROOT/install.sh"
}
@test "#95 savia-travel-ops.sh instala Claude Code con versión exacta" {
  no_finding scripts/savia-travel-ops.sh NPM_G_UNPINNED
  grep -Eq 'npm install -g "?@anthropic-ai/claude-code@[0-9]+\.[0-9]+\.[0-9]+' "$ROOT/scripts/savia-travel-ops.sh"
}

# ---------------------------------------------------------------- #83
@test "#83 savia-vaults se instala desde su fuente con lock, no del registro sin versión" {
  no_finding projects/savia-vaults/scripts/install.sh NPM_G_UNPINNED
  no_finding projects/savia-vaults/scripts/install.sh NPM_INSTALL
  grep -q 'npm ci' "$ROOT/projects/savia-vaults/scripts/install.sh"
  grep -q 'npm link' "$ROOT/projects/savia-vaults/scripts/install.sh"
}
@test "#83 savia-vaults/install.sh define SCRIPT_DIR (bajo set -u no aborta)" {
  grep -Eq '^SCRIPT_DIR=' "$ROOT/projects/savia-vaults/scripts/install.sh"
}

# -------------------------------------------- #84, #89, #93 (G2)
@test "#84 emergency-setup.sh no canaliza un instalador remoto a sh" {
  no_finding scripts/emergency-setup.sh PIPE_SHELL
  grep -q 'verified-installer.sh' "$ROOT/scripts/emergency-setup.sh"
}
@test "#93 savia-shield-setup.sh no canaliza un instalador remoto a sh" {
  no_finding scripts/savia-shield-setup.sh PIPE_SHELL
  grep -q 'verified-installer.sh' "$ROOT/scripts/savia-shield-setup.sh"
}
@test "#93 (mismo defecto) setup-savia-dual.sh no canaliza un instalador remoto a sh" {
  no_finding scripts/setup-savia-dual.sh PIPE_SHELL
}
@test "#89 opencode-install.sh v1 no ejecuta opencode.ai/install: usa npm con versión" {
  no_finding scripts/opencode-install.sh PIPE_SHELL
  ! grep -q 'opencode.ai/install' "$ROOT/scripts/opencode-install.sh"
  run env SAVIA_HOME="$T/h" bash "$ROOT/scripts/opencode-install.sh" --flavor v1 --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"npm install opencode-ai@1.19.3"* ]]
}

# instalador verificado: comportamiento con curl simulado
mk_curl() { # contenido del instalador servido
  mkdir -p "$T/bin"
  printf '%s\n' "$1" > "$T/served.sh"
  cat > "$T/bin/curl" <<EOF
#!/usr/bin/env bash
out=""
while [ \$# -gt 0 ]; do case "\$1" in -o) out="\$2"; shift 2 ;; *) shift ;; esac; done
[ -n "\$out" ] || exit 99
cp "$T/served.sh" "\$out"
EOF
  chmod +x "$T/bin/curl"
}
@test "#84/#93 el instalador con hash distinto al fijado no se ejecuta" {
  mk_curl "touch '$T/EJECUTADO'"
  run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh $(printf '0%.0s' {1..64})"
  [ "$status" -ne 0 ]
  [ ! -e "$T/EJECUTADO" ]
  [[ "$output" == *"SHA-256"* ]]
}
@test "#84/#93 el instalador con el hash fijado se ejecuta y recibe sus variables" {
  mk_curl "echo \"v=\$OLLAMA_VERSION\" > '$T/EJECUTADO'"
  sha="$(sha256sum "$T/served.sh" | cut -d' ' -f1)"
  run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh $sha OLLAMA_VERSION=9.9.9"
  [ "$status" -eq 0 ]
  [ "$(cat "$T/EJECUTADO")" = "v=9.9.9" ]
}
@test "#84/#93 un hash fijado malformado es error, no se descarga nada" {
  mk_curl "touch '$T/EJECUTADO'"
  run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh abc"
  [ "$status" -ne 0 ]
  [ ! -e "$T/EJECUTADO" ]
}
@test "#84/#93 ollama fijado: versión exacta, URL de una etiqueta y hash de 64 hex" {
  run bash -c "source '$LIB'; echo \"\$OLLAMA_PINNED_VERSION|\$OLLAMA_INSTALLER_URL|\$OLLAMA_INSTALLER_SHA256\""
  [ "$status" -eq 0 ]
  IFS='|' read -r ver url sha <<<"$output"
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
  [[ "$url" == "https://raw.githubusercontent.com/ollama/ollama/v$ver/scripts/install.sh" ]]
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]]
}

# ------------------------------------------------------------ #94 (G5)
@test "#94 savia-shield-setup.sh instala Presidio con --require-hashes contra un lock" {
  no_finding scripts/savia-shield-setup.sh PIP_NO_HASHES
  lock="$ROOT/scripts/requirements/shield-presidio.lock.txt"
  [ -f "$lock" ]
  grep -Eq '^presidio-analyzer==' "$lock"
  grep -Eq '^presidio-anonymizer==' "$lock"
  # cada requisito lleva al menos un hash
  ! awk '/^[a-z0-9]/ && !/\\$/' "$lock" | grep -q .
}

# ---------------------------------------------------------------- #59
@test "#59 SECURITY.md enlaza el reporte privado de vulnerabilidades" {
  grep -q 'https://github.com/gonzalezpazmonica/savia/security/advisories/new' "$ROOT/SECURITY.md"
}

# ── Supervivientes de la auditoría de mutación 2b (A10, A11, A12, A14, A15) ──
# Ref: docs/evidence/mutacion/20261129-barridos-b-supervivientes.md

# curl simulado que deja marca de cada invocación y sirve el instalador.
mk_curl_marked() {
  mk_curl "$1"
  sed -i "2i echo called >> '$T/CURL_CALLED'" "$T/bin/curl"
}

@test "A10: hash fijado de 63, 65 hex o 'abc' → status 2 y no se invoca curl" {
  mk_curl_marked "touch '$T/EJECUTADO'"
  for h in abc "$(printf 'a%.0s' {1..63})" "$(printf 'a%.0s' {1..65})" "$(printf 'A%.0s' {1..64})"; do
    run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh '$h'"
    echo "h=$h status=$status"
    [ "$status" -eq 2 ]
  done
  [ ! -e "$T/CURL_CALLED" ]
  [ ! -e "$T/EJECUTADO" ]
}

@test "A11: un argumento que no es VAR=valor → status 2, no se ejecuta ni se descarga" {
  mk_curl_marked "true"
  sha="$(sha256sum "$T/served.sh" | cut -d' ' -f1)"
  run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh $sha 'touch $T/X'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"VAR=valor"* ]]
  [ ! -e "$T/X" ]
  [ ! -e "$T/CURL_CALLED" ]
}

@test "A12: el código de salida del instalador verificado se propaga (exit 7 → 7)" {
  mk_curl "exit 7"
  sha="$(sha256sum "$T/served.sh" | cut -d' ' -f1)"
  run env PATH="$T/bin:$PATH" bash -c "source '$LIB'; savia_run_verified_installer https://example.invalid/i.sh $sha"
  [ "$status" -eq 7 ]
}

# PATH sin ollama: curl simulado delante y solo /usr/bin y /bin detrás.
# Contesta OK a las sondas (conectividad, modelo, salud) y falla la descarga
# del instalador, así que savia_install_ollama_pinned devuelve error.
mk_caller_env() {
  mkdir -p "$T/bin" "$T/home"
  cat > "$T/bin/curl" <<'EOF2'
#!/usr/bin/env bash
for a in "$@"; do [ "$a" = "-o" ] && exit 22; done
echo '{"models":[{"name":"qwen2.5:7b"}]}'
EOF2
  chmod +x "$T/bin/curl"
  # python3: las sondas de import de Presidio/spaCy responden «instalado»;
  # todo lo demás va al intérprete real.
  local real_py; real_py="$(command -v python3)"
  printf '#!/usr/bin/env bash\ncase "$*" in *presidio_analyzer*|*spacy*) exit 0 ;; esac\nexec %q "$@"\n' "$real_py" > "$T/bin/python3"
  chmod +x "$T/bin/python3"
  CALLER_PATH="$T/bin:/usr/bin:/bin"
  run env PATH="$CALLER_PATH" bash -c 'command -v ollama'
  [ "$status" -ne 0 ]
}

@test "A15: emergency-setup.sh aborta si el instalador verificado de Ollama falla" {
  [ "$(uname -s)" = Linux ] || skip "rama Linux del instalador"
  mk_caller_env
  cd "$T"
  run env -i HOME="$T/home" PATH="$CALLER_PATH" EMERGENCY_MEMINFO=/dev/null \
    bash "$ROOT/scripts/emergency-setup.sh"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Instalación de Ollama fallida"* ]]
  [[ "$output" != *"✓"*"Ollama instalado"* ]]
  [[ "$output" != *"[3/5]"* ]]
}

@test "A14: savia-shield-setup.sh no da Ollama por instalado si el instalador falla" {
  [ "$(uname -s)" = Linux ] || skip "rama Linux del instalador"
  mk_caller_env
  # El guion mira además /usr/local/bin/ollama a pelo; en una máquina con Ollama
  # instalado esa ruta existe. La copia solo cambia esa ruta: la rama de fallo
  # del instalador (la que se prueba) queda intacta.
  mkdir -p "$T/scripts"
  cp -r "$ROOT/scripts/lib" "$T/scripts/lib"
  sed "s#/usr/local/bin/ollama#$T/no-ollama/ollama#" "$ROOT/scripts/savia-shield-setup.sh" > "$T/scripts/savia-shield-setup.sh"
  ! grep -q /usr/local/bin/ollama "$T/scripts/savia-shield-setup.sh"
  diff <(grep -n 'PIPESTATUS\|Instalación de Ollama fallida\|instalador verificado' "$ROOT/scripts/savia-shield-setup.sh") \
       <(grep -n 'PIPESTATUS\|Instalación de Ollama fallida\|instalador verificado' "$T/scripts/savia-shield-setup.sh")
  mkdir -p "$T/home/.savia"; echo tok > "$T/home/.savia/shield-token"
  cd "$T"
  run env -i HOME="$T/home" PATH="$CALLER_PATH" bash "$T/scripts/savia-shield-setup.sh"
  echo "$output"
  [[ "$output" == *"WARN"*"Instalación de Ollama fallida"* ]]
  [[ "$output" != *"instalado (instalador verificado)"* ]]
}
