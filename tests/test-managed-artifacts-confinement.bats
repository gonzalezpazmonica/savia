#!/usr/bin/env bats
# Auditoria Codex scripts/lib (P1): propiedad por linea exacta, confinamiento al root, sin symlinks.

setup() {
  ROOT_REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LIB="$ROOT_REPO/scripts/lib/managed_artifacts.py"
  T="$(mktemp -d)"
  R="$T/root"; X="$T/ext"
  mkdir -p "$R/.git" "$X"
  printf 'plantilla\n' > "$T/tpl"
}

teardown() { command rm -rf "$T"; }

ma() { python3 "$LIB" "$1" --root "$R" --artifact-id art --target "$2" --template "$T/tpl"; }

@test "uninstall rechaza target fuera del root aunque lleve la marca exacta" {
  printf 'datos\n# managed-by: savia art v1 2026\n' > "$X/f"
  run ma uninstall "$X/f"
  [ "$status" -ne 0 ]
  [ -f "$X/f" ]
}

@test "install rechaza target fuera del root y no lo toca" {
  printf 'datos\n# managed-by: savia art v1 2026\n' > "$X/f"
  before=$(sha256sum "$X/f")
  run ma install "$X/f"
  [ "$status" -ne 0 ]
  [ "$(sha256sum "$X/f")" = "$before" ]
}

@test "fichero externo con la marca embebida: uninstall e install no lo tocan" {
  printf 'echo "# managed-by: savia art"\n' > "$X/f"
  before=$(sha256sum "$X/f")
  run ma uninstall "$X/f"; [ "$status" -ne 0 ]
  run ma install "$X/f"; [ "$status" -ne 0 ]
  [ "$(sha256sum "$X/f")" = "$before" ]
}

@test "dentro del root, marca a media linea no cuenta como propiedad" {
  printf 'x = "# managed-by: savia art v1"\n' > "$R/f"
  before=$(sha256sum "$R/f")
  run ma uninstall "$R/f"; [ "$status" -ne 0 ]
  run ma install "$R/f"; [ "$status" -ne 0 ]
  [ "$(sha256sum "$R/f")" = "$before" ]
}

@test "marca de otro artifact con prefijo comun no cuenta como propiedad" {
  printf '# managed-by: savia art-otro v1 2026\n' > "$R/f"
  run ma uninstall "$R/f"; [ "$status" -ne 0 ]
  [ -f "$R/f" ]
}

@test "symlink dentro del root hacia fichero externo: install y uninstall rechazan" {
  printf 'ext\n# managed-by: savia art v1 2026\n' > "$X/f"
  ln -s "$X/f" "$R/link"
  before=$(sha256sum "$X/f")
  run ma install "$R/link"; [ "$status" -ne 0 ]
  run ma uninstall "$R/link"; [ "$status" -ne 0 ]
  [ -L "$R/link" ]
  [ "$(sha256sum "$X/f")" = "$before" ]
}

@test "symlink colgante dentro del root: install no escribe fuera" {
  ln -s "$X/nuevo" "$R/link"
  run ma install "$R/link"
  [ "$status" -ne 0 ]
  [ ! -e "$X/nuevo" ]
}

@test "camino feliz: install y uninstall con marca exacta dentro del root" {
  run ma install "$R/sub/f"
  [ "$status" -eq 0 ]
  grep -q '^# managed-by: savia art v1 ' "$R/sub/f"
  run ma uninstall "$R/sub/f"
  [ "$status" -eq 0 ]
  [ ! -e "$R/sub/f" ]
}
