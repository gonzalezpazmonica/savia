#!/usr/bin/env bats
# Auditoría externa 2026-12-11: always-on-install-cron.sh — rutas con metacaracteres y fallo de crontab.
set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WORK="$BATS_TEST_TMPDIR/w"
  mkdir -p "$WORK"
  # Copia del script en una ruta con metacaracteres de shell.
  EVIL="$WORK/a;touch $WORK/PWNED;b"
  mkdir -p "$EVIL/always-on/detectors"
  cp "$REPO_ROOT/scripts/always-on-install-cron.sh" "$EVIL/"
  : > "$EVIL/always-on-runner.sh"
  for d in sprint-blocker-watch pr-stale-watch drift-daily dependency-cve-watch memory-consolidation; do
    : > "$EVIL/always-on/detectors/$d.sh"
  done
  # crontab falso que falla al instalar.
  mkdir -p "$WORK/bin"
  printf '#!/bin/sh\n[ "$1" = "-l" ] && exit 1\ncat >/dev/null\nexit 1\n' > "$WORK/bin/crontab"
  chmod +x "$WORK/bin/crontab"
}

@test "audit: dry-run escapa la ruta para el shell de cron" {
  run bash "$EVIL/always-on-install-cron.sh" --dry-run
  [ "$status" -eq 0 ]
  # La ruta con ';' nunca debe aparecer sin escapar en una linea de cron.
  ! printf '%s\n' "$output" | grep -E '^[0-9*]' | grep -F "a;touch"
}

@test "audit: install sale distinto de cero si crontab falla" {
  PATH="$WORK/bin:$PATH" run bash "$EVIL/always-on-install-cron.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Installed"* ]]
}
