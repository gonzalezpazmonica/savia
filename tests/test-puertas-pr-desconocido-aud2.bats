#!/usr/bin/env bats
# Auditoría externa de las puertas de PR (2026-12-11): un escaneo que no pudo medir no es «limpio».
#  - G7 (pr-plan-gates.sh) daba "0 violations" ante un resultado `unknown` del escáner de confidencialidad.
#  - check_secrets (validate-ci-local.sh) daba PASS cuando grep fallaba al leer ficheros.
# Todo en directorio temporal de bats; sin red ni ~/.savia.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  TMP="$(mktemp -d -p "$BATS_TEST_TMPDIR")"
}

teardown() { chmod -R u+rwx "$TMP" 2>/dev/null || true; }

# Repo falso con un escáner de confidencialidad simulado (cuerpo en $1) y el g7 real cargado.
run_g7() {
  mkdir -p "$TMP/scripts"
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$TMP/scripts/confidentiality-scan.sh"
  run bash -c "cd '$TMP' && eval \"\$(sed -n '/^g7()/,/^}/p' '$REPO_ROOT/scripts/pr-plan-gates.sh')\" && g7"
}

@test "G7: resultado unknown con exit 0 NO pasa (falla)" {
  run_g7 'echo "WARN: escaneo incompleto"; echo "gate-result: {\"result\":\"unknown\",\"gaps\":[{\"check\":\"diff\",\"reason\":\"unreadable\"}]}"; exit 0'
  [[ "$output" == FAIL* ]]
}

@test "G7: el escáner sin línea gate-result no pasa" {
  run_g7 'echo "Confidentiality Scanner"; exit 0'
  [[ "$output" == FAIL* ]]
}

@test "G7: exit distinto de cero sin BLOCKED no pasa" {
  run_g7 'echo "boom"; exit 3'
  [[ "$output" == FAIL* ]]
}

@test "G7: pide al escáner SAVIA_GATE_UNKNOWN=block" {
  run_g7 'if [ "${SAVIA_GATE_UNKNOWN:-}" = block ]; then echo "gate-result: {\"result\":\"clean\",\"gaps\":[]}"; exit 0; fi; echo "gate-result: {\"result\":\"unknown\",\"gaps\":[{\"check\":\"x\",\"reason\":\"limit\"}]}"; exit 0'
  [ "$output" = "0 violations" ]
}

@test "G7: resultado clean con exit 0 pasa" {
  run_g7 'echo "gate-result: {\"result\":\"clean\",\"gaps\":[]}"; exit 0'
  [ "$output" = "0 violations" ]
}

@test "G7: findings sigue fallando" {
  run_g7 'echo "FAIL x"; echo "BLOCKED"; echo "gate-result: {\"result\":\"findings\",\"gaps\":[]}"; exit 1'
  [[ "$output" == FAIL* ]]
}

run_secrets() {
  mkdir -p "$TMP/ci"
  run bash -c "cd '$TMP/repo' && TMPDIR_CI='$TMP/ci' && eval \"\$(sed -n '/^check_secrets()/,/^}/p' '$REPO_ROOT/scripts/validate-ci-local.sh')\" && check_secrets; cat '$TMP/ci/6-secrets'"
}

@test "check_secrets: un fichero ilegible (error de grep) no da PASS" {
  [ "$(id -u)" -ne 0 ] || skip "root lee todo"
  mkdir -p "$TMP/repo"; echo ok > "$TMP/repo/a.md"; echo x > "$TMP/repo/b.md"; chmod 000 "$TMP/repo/b.md"
  run_secrets
  [[ "$output" == FAIL* ]]
}

@test "check_secrets: árbol limpio sigue dando PASS" {
  mkdir -p "$TMP/repo"; echo ok > "$TMP/repo/a.md"
  run_secrets
  [[ "$output" == "PASS No secrets detected" ]]
}

@test "check_secrets: patrón de 52 caracteres sigue dando WARN" {
  mkdir -p "$TMP/repo"; printf '%s\n' "$(printf 'a%.0s' $(seq 52))" > "$TMP/repo/a.md"
  run_secrets
  [[ "$output" == WARN* ]]
}
