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
  # Sin `run`: el errexit de bats aborta el test si `ln` falla (con `run` el fallo se tragaba, review r1 P1-1).
  path_farm "$BATS_TEST_TMPDIR/farm" 'timeout' "$src" "$src"
  [ -L "$BATS_TEST_TMPDIR/farm/keep" ]
  [ -L "$BATS_TEST_TMPDIR/farm/roto" ]
  [ ! -e "$BATS_TEST_TMPDIR/farm/timeout" ] && [ ! -L "$BATS_TEST_TMPDIR/farm/timeout" ]
}

@test "path_farm: fail-closed, un ln fallido devuelve distinto de 0 aunque la última entrada sea una exclusión" {
  src="$BATS_TEST_TMPDIR/src2"; mkdir -p "$src"
  printf '#!/bin/sh\n' > "$src/aaa"; chmod +x "$src/aaa"
  printf '#!/bin/sh\n' > "$src/timeout"; chmod +x "$src/timeout"
  mkdir "$BATS_TEST_TMPDIR/farm2"; chmod 555 "$BATS_TEST_TMPDIR/farm2"
  run path_farm "$BATS_TEST_TMPDIR/farm2" 'timeout' "$src"
  chmod 755 "$BATS_TEST_TMPDIR/farm2"
  [ "$status" -ne 0 ]
}
