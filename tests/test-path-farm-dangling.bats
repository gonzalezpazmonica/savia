#!/usr/bin/env bats
# Regresión CI 2026-12-05 (#1775): el PATH recortado de los tests «sin timeout/python3/jq» falló en el runner porque
# /usr/bin tenía un enlace roto (grub-ntldr-img). `[[ -e ]]` lo daba por ausente y el segundo `ln -s` (/bin → /usr/bin)
# fallaba con «Already exists». El helper path_farm debe tolerar enlaces rotos y directorios repetidos.

load fixtures/savia-control/setup

@test "path_farm: enlace roto y directorio repetido no rompen la construcción, y la exclusión se respeta" {
  src="$BATS_TEST_TMPDIR/src"; mkdir -p "$src"
  printf '#!/bin/sh\n' > "$src/keep"; chmod +x "$src/keep"
  printf '#!/bin/sh\n' > "$src/timeout"; chmod +x "$src/timeout"
  ln -s "$src/no-existe" "$src/roto"
  run path_farm "$BATS_TEST_TMPDIR/farm" 'timeout' "$src" "$src"
  [ "$status" -eq 0 ]
  [ -L "$BATS_TEST_TMPDIR/farm/keep" ]
  [ -L "$BATS_TEST_TMPDIR/farm/roto" ]
  [ ! -e "$BATS_TEST_TMPDIR/farm/timeout" ] && [ ! -L "$BATS_TEST_TMPDIR/farm/timeout" ]
}
