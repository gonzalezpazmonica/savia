#!/usr/bin/env bats

setup() {
  TEST_TMP="$(mktemp -d "${TMPDIR:-/tmp}/restauracion-1223.XXXXXX")"
  export HOME="$TEST_TMP/home" TMPDIR="$TEST_TMP/tmp"
  mkdir -p "$HOME" "$TMPDIR" "$TEST_TMP/src" "$TEST_TMP/pkg"
  TAR_BIN="$(command -v tar)"
  TRAVEL="$BATS_TEST_DIRNAME/../scripts/savia-travel.sh"
}

teardown() { rm -rf "$TEST_TMP"; }

make_package() {
  local archive="$TEST_TMP/plain.tar.gz"
  "$TAR_BIN" czf "$archive" -C "$TEST_TMP/src" .
  openssl enc -aes-256-cbc -salt -pbkdf2 -iter 100000 -pass pass:fixture \
    -in "$archive" -out "$TEST_TMP/pkg/savia-backup.enc" 2>/dev/null
  sha256sum "$TEST_TMP/pkg/savia-backup.enc" | cut -d' ' -f1 > "$TEST_TMP/pkg/savia-backup.manifest"
}

@test "restauración correcta deja el contenido idéntico al original" {
  printf 'contenido\0binario\n' > "$TEST_TMP/src/original.bin"
  mkdir "$TEST_TMP/src/sub"
  printf 'texto exacto\n' > "$TEST_TMP/src/sub/nota.txt"
  make_package

  run bash "$TRAVEL" unpack "$TEST_TMP/pkg" fixture

  [ "$status" -eq 0 ]
  cmp "$TEST_TMP/src/original.bin" "$HOME/claude/original.bin"
  cmp "$TEST_TMP/src/sub/nota.txt" "$HOME/claude/sub/nota.txt"
}

@test "paquete con hash incorrecto falla y preserva archivos preexistentes" {
  printf 'nuevo\n' > "$TEST_TMP/src/new.txt"
  make_package
  mkdir -p "$HOME/claude"
  printf 'intacto\n' > "$HOME/claude/keep.txt"
  printf 'hash-falso\n' > "$TEST_TMP/pkg/savia-backup.manifest"

  run bash "$TRAVEL" unpack "$TEST_TMP/pkg" fixture

  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/claude/keep.txt")" = "intacto" ]
  [ ! -e "$HOME/claude/new.txt" ]
}

@test "fallo de tar a mitad termina con error y elimina solo lo parcial creado" {
  printf 'nuevo\n' > "$TEST_TMP/src/new.txt"
  make_package
  mkdir -p "$HOME/claude"
  printf 'intacto\n' > "$HOME/claude/keep.txt"
  mkdir "$TEST_TMP/bin"
  cat > "$TEST_TMP/bin/tar" <<EOF
#!/bin/sh
case "\$*" in
  # Solo la extracción escribe: el sondeo «--version» y los listados van al tar real.
  xzf*) mkdir -p "\$HOME/claude"; printf parcial > "\$HOME/claude/new.txt"; exit 23 ;;
  *) exec "$TAR_BIN" "\$@" ;;
esac
EOF
  chmod +x "$TEST_TMP/bin/tar"

  run env PATH="$TEST_TMP/bin:$PATH" bash "$TRAVEL" unpack "$TEST_TMP/pkg" fixture

  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/claude/keep.txt")" = "intacto" ]
  [ ! -e "$HOME/claude/new.txt" ]
  [[ "$output" != *"Unpack complete"* ]]
}

@test "descifrado fallido no altera el paquete cifrado ni el destino existente" {
  mkdir -p "$HOME/claude"
  printf 'intacto\n' > "$HOME/claude/keep.txt"
  printf 'no es ciphertext' > "$TEST_TMP/pkg/savia-backup.enc"
  sha256sum "$TEST_TMP/pkg/savia-backup.enc" | cut -d' ' -f1 > "$TEST_TMP/pkg/savia-backup.manifest"
  local before
  before="$(sha256sum "$TEST_TMP/pkg/savia-backup.enc" | cut -d' ' -f1)"

  run bash "$TRAVEL" unpack "$TEST_TMP/pkg" wrong

  [ "$status" -ne 0 ]
  [ "$(sha256sum "$TEST_TMP/pkg/savia-backup.enc" | cut -d' ' -f1)" = "$before" ]
  [ "$(cat "$HOME/claude/keep.txt")" = "intacto" ]
}
