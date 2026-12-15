#!/usr/bin/env bats
# Auditoría externa de always-on (SE-279): instalador de cron, runner y reporter.
# Todo en un directorio temporal con un `crontab` falso en el PATH; nunca toca
# el crontab real, ~/.savia ni la red.

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  TMP="$(mktemp -d "${BATS_TMPDIR:-/tmp}/aon-XXXXXX")"
  export TMP
  mkdir -p "$TMP/bin"
  export CRON_STORE="$TMP/crontab.store"
  cat > "$TMP/bin/crontab" <<'FAKE'
#!/usr/bin/env bash
case "${1:-}" in
  -l)
    if [[ -e "${CRON_READ_FAIL:-/nonexistent}" ]]; then
      echo "crontab: cannot read spool: permission denied" >&2; exit 2
    fi
    if [[ ! -e "$CRON_STORE" ]]; then
      echo "no crontab for tester" >&2; exit 1
    fi
    cat "$CRON_STORE" ;;
  -)
    if [[ -e "${CRON_WRITE_FAIL:-/nonexistent}" ]]; then
      cat >/dev/null; echo "crontab: write failed" >&2; exit 1
    fi
    cat > "$CRON_STORE" ;;
esac
FAKE
  chmod +x "$TMP/bin/crontab"
  export PATH="$TMP/bin:$PATH"
}

teardown() {
  [[ -n "${TMP:-}" && -d "$TMP" ]] && rm -rf -- "$TMP"
}

# Copia del instalador en $1/scripts con un detector de cada id del calendario.
make_install_tree() {
  local base="$1"
  mkdir -p "$base/scripts/always-on/detectors"
  cp "$REPO/scripts/always-on-install-cron.sh" "$base/scripts/"
  : > "$base/scripts/always-on-runner.sh"
  for d in sprint-blocker-watch pr-stale-watch drift-daily dependency-cve-watch memory-consolidation; do
    : > "$base/scripts/always-on/detectors/$d.sh"
  done
}

BEGIN_M="# >>> SE-279 always-on detectors >>>"
END_M="# <<< SE-279 always-on detectors <<<"

@test "instalador: rutas con metacaracteres del shell no ejecutan nada en cron" {
  local base="$TMP/x;touch centinela;#"
  make_install_tree "$base"
  run bash "$base/scripts/always-on-install-cron.sh" --dry-run
  [ "$status" -eq 0 ]
  mkdir -p "$TMP/run"
  local n=0 line cmd
  while IFS= read -r line; do
    [[ "$line" =~ ^[0-9*] ]] || continue
    cmd="$(printf '%s' "$line" | cut -d' ' -f6-)"
    ( cd "$TMP/run" && sh -c "$cmd" >/dev/null 2>&1 ) || true
    n=$((n+1))
  done <<< "$output"
  [ "$n" -ge 1 ]
  [ ! -e "$TMP/run/centinela" ]
}

@test "instalador: --remove con marcador inicial y sin final no borra tareas ajenas y aborta" {
  make_install_tree "$TMP/ok"
  printf '%s\n%s\n%s\n' "$BEGIN_M" "0 1 * * * x" "30 3 * * * backup-ajeno" > "$CRON_STORE"
  cp "$CRON_STORE" "$TMP/antes"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh" --remove
  [ "$status" -ne 0 ]
  cmp "$CRON_STORE" "$TMP/antes"
}

@test "instalador: install con bloque incompleto aborta sin escribir" {
  make_install_tree "$TMP/ok"
  printf '%s\n%s\n' "30 3 * * * backup-ajeno" "$END_M" > "$CRON_STORE"
  cp "$CRON_STORE" "$TMP/antes"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh"
  [ "$status" -ne 0 ]
  cmp "$CRON_STORE" "$TMP/antes"
}

@test "instalador: un fallo al leer el crontab no escribe uno nuevo" {
  make_install_tree "$TMP/ok"
  printf '%s\n' "30 3 * * * backup-ajeno" > "$CRON_STORE"
  cp "$CRON_STORE" "$TMP/antes"
  touch "$TMP/readfail"; export CRON_READ_FAIL="$TMP/readfail"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh"
  [ "$status" -ne 0 ]
  cmp "$CRON_STORE" "$TMP/antes"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh" --remove
  [ "$status" -ne 0 ]
  cmp "$CRON_STORE" "$TMP/antes"
}

@test "instalador: sin crontab previo instala y reinstalar no duplica" {
  make_install_tree "$TMP/ok"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh"
  [ "$status" -eq 0 ]
  run bash "$TMP/ok/scripts/always-on-install-cron.sh"
  [ "$status" -eq 0 ]
  [ "$(grep -cF "$BEGIN_M" "$CRON_STORE")" -eq 1 ]
  [ "$(grep -cF "$END_M" "$CRON_STORE")" -eq 1 ]
}

@test "instalador: --remove con par completo quita solo el bloque" {
  make_install_tree "$TMP/ok"
  printf '%s\n' "30 3 * * * backup-ajeno" > "$CRON_STORE"
  bash "$TMP/ok/scripts/always-on-install-cron.sh"
  printf '%s\n' "45 4 * * * otra-ajena" >> "$CRON_STORE"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh" --remove
  [ "$status" -eq 0 ]
  grep -qF "backup-ajeno" "$CRON_STORE"
  grep -qF "otra-ajena" "$CRON_STORE"
  ! grep -qF "SE-279 always-on" "$CRON_STORE"
}

@test "instalador: fallo al escribir el crontab no declara éxito" {
  make_install_tree "$TMP/ok"
  touch "$TMP/wfail"; export CRON_WRITE_FAIL="$TMP/wfail"
  run bash "$TMP/ok/scripts/always-on-install-cron.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Installed"* ]]
}

# --- runner ---
make_runner_tree() {
  local id="$1" body="$2"
  mkdir -p "$TMP/s/scripts/always-on/detectors"
  cp "$REPO/scripts/always-on-runner.sh" "$TMP/s/scripts/"
  printf '#!/usr/bin/env bash\n%s\n' "$body" > "$TMP/s/scripts/always-on/detectors/$id.sh"
}

@test "runner: detector con JSON válido pero salida no cero cuenta como fallo y se desactiva" {
  make_runner_tree d1 'echo "{\"triggered\":false}"; exit 7'
  for i in 1 2 3; do
    run env PROJECT_ROOT="$TMP/root" bash "$TMP/s/scripts/always-on-runner.sh" d1
    [ "$status" -ne 0 ]
    [[ "$output" == *'"status":"error"'* ]]
  done
  [[ "$output" == *'"disabled":true'* ]]
  run env PROJECT_ROOT="$TMP/root" bash "$TMP/s/scripts/always-on-runner.sh" d1
  [[ "$output" == *'"status":"disabled"'* ]]
}

@test "runner: salida que no es JSON cuenta como fallo" {
  make_runner_tree d2 'echo "esto no es json"'
  run env PROJECT_ROOT="$TMP/root" bash "$TMP/s/scripts/always-on-runner.sh" d2
  [[ "$output" == *'"status":"error"'* ]]
}

@test "runner: detector sano sigue dando clear" {
  make_runner_tree d3 'echo "{\"triggered\":false}"'
  run env PROJECT_ROOT="$TMP/root" bash "$TMP/s/scripts/always-on-runner.sh" d3
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status":"clear"'* ]]
}

# --- reporter: doble opt-in antes del LLM ---
make_reporter_tree() {
  mkdir -p "$TMP/r/scripts/always-on/reporters" "$TMP/r/output/agent-runs"
  cp "$REPO/scripts/always-on/reporters/generic-alert.sh" "$TMP/r/scripts/always-on/reporters/"
  cp "$REPO/scripts/savia-double-optin-check.sh" "$TMP/r/scripts/"
  cat > "$TMP/bin/savia-dual" <<'FAKE'
#!/usr/bin/env bash
touch "$TMP/llm-llamado"
echo '{"content":"informe LLM"}'
FAKE
  chmod +x "$TMP/bin/savia-dual"
  export SAVIA_OPTIN_AUDIT_LOG="$TMP/optin.log"
}

run_reporter() {
  run bash "$TMP/r/scripts/always-on/reporters/generic-alert.sh" \
    --detector d --data '{"triggered":true}' --output "$TMP/out.md" "$@"
}

@test "reporter: sin doble opt-in no invoca el LLM" {
  make_reporter_tree
  run_reporter
  [ "$status" -eq 0 ]
  [ ! -e "$TMP/llm-llamado" ]
  grep -q "Alert" "$TMP/out.md"
}

@test "reporter: solo la variable, sin flag, no invoca el LLM" {
  make_reporter_tree
  SAVIA_DUAL_FAILOVER_ENABLED=true run_reporter
  [ ! -e "$TMP/llm-llamado" ]
}

@test "reporter: solo el flag, sin variable, no invoca el LLM" {
  make_reporter_tree
  run_reporter --confirm-autonomous
  [ ! -e "$TMP/llm-llamado" ]
}

@test "reporter: con variable y flag sí invoca el LLM" {
  make_reporter_tree
  SAVIA_DUAL_FAILOVER_ENABLED=true run_reporter --confirm-autonomous
  [ "$status" -eq 0 ]
  [ -e "$TMP/llm-llamado" ]
  grep -q "informe LLM" "$TMP/out.md"
}
