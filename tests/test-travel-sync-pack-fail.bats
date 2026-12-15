#!/usr/bin/env bats
# savia-travel.sh sync: si pack falla, sync no puede informar exito.

setup() {
  REPO="$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d -t tsync.XXXXXX)"
  mkdir -p "$T/bin" "$T/usb"
  printf '#!/bin/sh\nexit 2\n' > "$T/bin/tar"; chmod +x "$T/bin/tar"
}
teardown() { [[ -n "${T:-}" ]] && rm -rf "$T"; }

@test "sync con tar fallando devuelve error y no imprime Sync complete" {
  PATH="$T/bin:$PATH" run bash "$REPO/scripts/savia-travel.sh" sync "$T/usb" pw
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sync complete"* ]]
  [ ! -f "$T/usb/savia-backup.manifest" ]
}
