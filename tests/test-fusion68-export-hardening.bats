#!/usr/bin/env bats
# Revisión Codex fusion68 (PR 1816): ancestros de la raíz, enlaces en specs,
# enumeración parcial y fallo de copia deben fallar cerrado.

REPO="${BATS_TEST_DIRNAME}/.."

setup() { T="$(mktemp -d)"; }
teardown() { chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"; }

mk_vault_tree() {
  mkdir -p "$T/r/scripts/lib" "$T/r/config" "$T/r/v"
  cp "$REPO/scripts/lib/uint.sh" "$T/r/scripts/lib/"
  cp "$REPO/scripts/vaults-export.sh" "$REPO/scripts/vaults-export-copy.py" "$T/r/scripts/"
  printf 'vaults:\n  v1:\n    path: v\n    max_confidentiality: N2\n' > "$T/r/config/vaults.yaml"
  printf -- '---\nconfidentiality: N1\n---\nok\n' > "$T/r/v/ok.md"
}

mk_find_shim() { # $1 = cuerpo del shim para la rama "-type f"
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *" -type f "* ]]; then
$1
else
  exec "$REALFIND" "\$@"
fi
EOF
  chmod +x "$T/shim/find"
}

@test "helper: rechaza un ancestro de la raíz que sea enlace" {
  mkdir -p "$T/real/dir/v" "$T/ext/v"
  printf -- '---\nconfidentiality: N1\n---\nok\n' > "$T/real/dir/v/a.md"
  printf -- '---\nconfidentiality: N1\n---\nfuera\n' > "$T/ext/v/a.md"
  ln -s "$T/ext" "$T/real/lnk"
  run python3 -I "$REPO/scripts/vaults-export-copy.py" "$T/real/lnk/v" a.md "$T/o/a.md" 5
  [ "$status" -eq 5 ]
  [ ! -e "$T/o/a.md" ]
  run python3 -I "$REPO/scripts/vaults-export-copy.py" "$T/real/dir/v" a.md "$T/o/a.md" 5
  [ "$status" -eq 0 ]
}

@test "vaults-export: find que falla a mitad no da éxito ni manifiesto" {
  mk_vault_tree
  printf -- '---\nconfidentiality: N1\n---\notro\n' > "$T/r/v/ok2.md"
  mk_find_shim "  \"$(command -v find)\" \"\$@\" | head -z -n 1
  exit 1"
  PATH="$T/shim:$PATH" run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/.vault-manifest.yaml" ]
  [[ "$output" != *"Export Complete"* ]]
}

@test "vaults-export: fallo al copiar no se cuenta como filtrado" {
  [[ "$(id -u)" -ne 0 ]] || skip "root escribe todo"
  mk_vault_tree
  mkdir -p "$T/out"
  chmod 555 "$T/out"
  run bash "$T/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Export Complete"* ]]
}

# ── exit-package ─────────────────────────────────────────────────────────────
mk_ws() {
  WS="$T/ws"
  mkdir -p "$WS/scripts" "$WS/output/agent-runs" "$WS/docs/specs"
  cp "$REPO/scripts/exit-package-generate.sh" "$REPO/scripts/exit-package-copy.py" "$WS/scripts/"
  cp -r "$REPO/scripts/lib" "$WS/scripts/"
  git -C "$WS" init -q 2>/dev/null
}

@test "exit-package: un spec enlace simbólico no se copia y aborta" {
  mk_ws
  printf -- '---\nconfidentiality: N1\n---\nfuera del repo\n' > "$T/externo.md"
  ln -s "$T/externo.md" "$WS/docs/specs/leak.spec.md"
  run bash "$WS/scripts/exit-package-generate.sh" generate --engagement e1 --dest "$T/out"
  [ "$status" -ne 0 ]
  [[ "$output" != *"GENERATION COMPLETE"* ]]
  ! grep -rq "fuera del repo" "$T/out" 2>/dev/null
}

@test "exit-package: recorrido parcial de specs no da GENERATION COMPLETE" {
  mk_ws
  echo "# a" > "$WS/docs/specs/a.spec.md"
  echo "# b" > "$WS/docs/specs/b.spec.md"
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *"*.spec.md"* ]]; then
  "$REALFIND" "\$@" | head -z -n 1
  exit 1
fi
exec "$REALFIND" "\$@"
EOF
  chmod +x "$T/shim/find"
  PATH="$T/shim:$PATH" run bash "$WS/scripts/exit-package-generate.sh" generate --engagement e1 --dest "$T/out"
  [ "$status" -ne 0 ]
  [[ "$output" != *"GENERATION COMPLETE"* ]]
}

@test "vaults-export: ancestro de la cúpula enlazado no exporta nada (flujo del wrapper)" {
  mk_vault_tree
  mkdir -p "$T/ext/v"
  printf -- '---\nconfidentiality: N1\n---\nSECRETO-FUERA\n' > "$T/ext/v/a.md"
  ln -s "$T/ext" "$T/r/lnk"
  printf 'vaults:\n  v2:\n    path: lnk/v\n    max_confidentiality: N2\n' >> "$T/r/config/vaults.yaml"
  run bash "$T/r/scripts/vaults-export.sh" --vault v2 --output "$T/out"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/.vault-manifest.yaml" ]
  [[ "$output" != *"Export Complete"* ]]
  ! grep -rq "SECRETO-FUERA" "$T/out" 2>/dev/null
  [ ! -e "$T/out/a.md" ]
}

@test "exit-package-copy: rechaza spec enlace y ancestro enlazado" {
  mkdir -p "$T/root/d" "$T/ext"
  echo fuera > "$T/ext/x.spec.md"
  ln -s "$T/ext/x.spec.md" "$T/root/l.spec.md"
  ln -s "$T/ext" "$T/root/dl"
  run python3 -I "$REPO/scripts/exit-package-copy.py" "$T/root" l.spec.md "$T/o/l.spec.md"
  [ "$status" -eq 4 ]
  run python3 -I "$REPO/scripts/exit-package-copy.py" "$T/root" dl/x.spec.md "$T/o/x.spec.md"
  [ "$status" -eq 4 ]
  [ ! -e "$T/o/l.spec.md" ]
}

@test "exit-package: spec sustituido por enlace entre comprobación y copia no se materializa" {
  mk_ws
  printf -- '---\nconfidentiality: N1\n---\nfuera del repo\n' > "$T/externo.md"
  echo "# a" > "$WS/docs/specs/a.spec.md"
  mkdir -p "$T/shim"
  REALCP="$(command -v cp)"
  # Simula la carrera: justo antes de cualquier cp, el spec pasa a ser enlace.
  cat > "$T/shim/cp" <<EOF
#!/usr/bin/env bash
ln -sf "$T/externo.md" "$WS/docs/specs/a.spec.md"
exec "$REALCP" "\$@"
EOF
  chmod +x "$T/shim/cp"
  PATH="$T/shim:$PATH" run bash "$WS/scripts/exit-package-generate.sh" generate --engagement e1 --dest "$T/out"
  ! grep -rq "fuera del repo" "$T/out" 2>/dev/null
  [ -z "$(find "$T/out" -type l 2>/dev/null)" ]
}

# ── Codex fusion73: ancestros de la raíz del wrapper ─────────────────────────
@test "vaults-export: wrapper invocado por un ancestro enlazado de la raíz no exporta" {
  mk_vault_tree
  mkdir -p "$T/real"
  mv "$T/r" "$T/real/r"
  ln -s "$T/real" "$T/viaenlace"
  run bash "$T/viaenlace/r/scripts/vaults-export.sh" --vault v1 --output "$T/out"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/.vault-manifest.yaml" ]
  [[ "$output" != *"Export Complete"* ]]
  [ ! -e "$T/out/ok.md" ]
}

@test "exit-package: wrapper invocado por un ancestro enlazado de la raíz no copia specs" {
  mk_ws
  echo "# a" > "$WS/docs/specs/a.spec.md"
  mkdir -p "$T/real"
  mv "$WS" "$T/real/ws"
  ln -s "$T/real" "$T/viaenlace"
  run bash "$T/viaenlace/ws/scripts/exit-package-generate.sh" generate --engagement e1 --dest "$T/out"
  [ "$status" -ne 0 ]
  [[ "$output" != *"GENERATION COMPLETE"* ]]
  [ -z "$(find "$T/out" -name '*.spec.md' 2>/dev/null)" ]
}

@test "exit-package-copy: la raíz con ancestro enlazado se rechaza" {
  mkdir -p "$T/real/root"
  echo x > "$T/real/root/a.spec.md"
  ln -s "$T/real" "$T/lnk"
  run python3 -I "$REPO/scripts/exit-package-copy.py" "$T/lnk/root" a.spec.md "$T/o/a.spec.md"
  [ "$status" -eq 4 ]
  [ ! -e "$T/o/a.spec.md" ]
}

@test "exit-package: spec sustituido por enlace tras el find y antes de copiar no se materializa (carrera real)" {
  mk_ws
  printf -- 'fuera del repo\n' > "$T/externo.md"
  echo "# a" > "$WS/docs/specs/a.spec.md"
  mkdir -p "$T/shim"
  REALFIND="$(command -v find)"
  cat > "$T/shim/find" <<EOF
#!/usr/bin/env bash
if [[ " \$* " == *"*.spec.md"* ]]; then
  "$REALFIND" "\$@"; rc=\$?
  ln -sf "$T/externo.md" "$WS/docs/specs/a.spec.md"
  exit \$rc
fi
exec "$REALFIND" "\$@"
EOF
  chmod +x "$T/shim/find"
  PATH="$T/shim:$PATH" run bash "$WS/scripts/exit-package-generate.sh" generate --engagement e1 --dest "$T/out"
  [ "$status" -ne 0 ]
  ! grep -rq "fuera del repo" "$T/out" 2>/dev/null
}

# ── Codex fusion77: la propia raíz de la cúpula es un enlace ─────────────────
@test "vaults-export: raíz de cúpula enlazada a directorio vacío aborta sin manifiesto" {
  mk_vault_tree
  mkdir -p "$T/ext/vacio"
  ln -s "$T/ext/vacio" "$T/r/vlink"
  printf 'vaults:\n  v3:\n    path: vlink\n    max_confidentiality: N2\n' >> "$T/r/config/vaults.yaml"
  run bash "$T/r/scripts/vaults-export.sh" --vault v3 --output "$T/out"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/.vault-manifest.yaml" ]
  [[ "$output" != *"Export Complete"* ]]
}

@test "vaults-export: raíz de cúpula enlace roto aborta sin manifiesto" {
  mk_vault_tree
  ln -s "$T/no-existe" "$T/r/vroto"
  printf 'vaults:\n  v4:\n    path: vroto\n    max_confidentiality: N2\n' >> "$T/r/config/vaults.yaml"
  run bash "$T/r/scripts/vaults-export.sh" --vault v4 --output "$T/out"
  [ "$status" -ne 0 ]
  [ ! -e "$T/out/.vault-manifest.yaml" ]
  [[ "$output" != *"Export Complete"* ]]
}

@test "helper --check-root: real 0, enlazada 5" {
  mkdir -p "$T/real"; ln -s "$T/real" "$T/lnk"
  run python3 -I "$REPO/scripts/vaults-export-copy.py" --check-root "$T/real"
  [ "$status" -eq 0 ]
  run python3 -I "$REPO/scripts/vaults-export-copy.py" --check-root "$T/lnk"
  [ "$status" -eq 5 ]
}
