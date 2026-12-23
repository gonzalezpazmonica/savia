#!/usr/bin/env bats
# nightly: serial (recorre el repo real con el lint de aritmética)
# Nocturna C8 (revisión r1): los 9 hallazgos nuevos del lint de aritmética sin uint se
# corrigen en su origen y la lista base no conserva entradas muertas.
# Un test por script corregido, más los dos de comportamiento (entorno y argumento
# hostiles que antes se evaluaban como aritmética) y el de «sin AVISO».

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  M="$(mktemp -d)"
}
teardown() {
  rm -rf "$M"
}

lint_repo() {
  run bash -c "bash '$REPO/scripts/lint-aritmetica-sin-uint.sh' --root '$REPO' 2>&1"
}

@test "lint: attack-surface-map.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/attack-surface-map\.sh:' <<<"$output"
}
@test "lint: check-daemon-auth.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/check-daemon-auth\.sh:' <<<"$output"
}
@test "lint: ci-bats-sombra-grupo.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/ci-bats-sombra-grupo\.sh:' <<<"$output"
}
@test "lint: ecosystem-marketplace-watch.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/ecosystem-marketplace-watch\.sh:' <<<"$output"
}
@test "lint: slm-data-prep.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/slm-data-prep\.sh:' <<<"$output"
}
@test "lint: subagent-scope-guard-check.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/subagent-scope-guard-check\.sh:' <<<"$output"
}
@test "lint: la lista base no tiene entradas muertas (sin AVISO)" {
  lint_repo
  ! grep -q '^AVISO:' <<<"$output"
}

@test "check-daemon-auth: umbral hostil del entorno no ejecuta ordenes" {
  S="$M/status"; mkdir "$S"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  for a in account1 account2; do
    printf '{"status":"running","ts":"%s"}' "$now" > "$S/$a-status.json"
  done
  run env SAVIA_DAEMON_STATUS_DIR="$S" \
    SAVIA_STALE_THRESHOLD_SECONDS="HOME[\$(touch $M/PWNED)]" \
    bash "$REPO/scripts/check-daemon-auth.sh"
  [ ! -e "$M/PWNED" ]
}

@test "attack-surface-map: report_rc con rc hostil no ejecuta ordenes y da FAILED" {
  fn="$(sed -n '/^report_rc()/,/^}/p' "$REPO/scripts/attack-surface-map.sh")"
  [ -n "$fn" ]
  run bash -c "$fn"$'\n'"report_rc tool 'HOME[\$(touch $M/PWNED)]' native"
  [ ! -e "$M/PWNED" ]
  [[ "$output" == *"FAILED"* ]]
}

# Tren A 2026-12-23 (revisión r1, P2-1): los cinco hallazgos que trae #1839.
@test "lint: agent-wait-idle.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/agent-wait-idle\.sh:' <<<"$output"
}
@test "lint: render-unit.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/lib/render-unit\.sh:' <<<"$output"
}
@test "lint: sovereignty-pack.sh sin hallazgos nuevos" {
  lint_repo
  ! grep -q '^scripts/sovereignty-pack\.sh:' <<<"$output"
}

@test "sovereignty-pack: --tier hostil no ejecuta ordenes y falla" {
  run env HOME="$M" SAVIA_SOVEREIGNTY_CACHE="$M/cache" \
    bash "$REPO/scripts/sovereignty-pack.sh" --dry-run --tier "HOME[\$(touch $M/PWNED)]"
  [ ! -e "$M/PWNED" ]
  [ "$status" -eq 2 ]
  [[ "$output" == *"--tier"* ]]
}
