#!/usr/bin/env bats
# Auditoría externa 2026-12-11: convertidor OpenCode y catálogo de agentes.
# Todo en directorios temporales; sin red ni ~/.savia.
CONV="scripts/agents-opencode-convert.sh"
CAT="scripts/agents-catalog-sync.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  T="$(mktemp -d)"
  mkdir -p "$T/src" "$T/dst"
}
teardown() { rm -rf "$T"; cd /; }

mk_agent() { # dir name allowlist-line(optional)
  { printf -- '---\nname: %s\ndescription: x\nmodel_tier: mid\n' "$2"
    [[ -n "${3:-}" ]] && printf 'permission.task:\n  allowlist: %s\n' "$3"
    printf -- '---\nbody\n'; } > "$1/$2.md"
}

@test "convert --check detecta ampliación de allowlist de Task" {
  mk_agent "$T/src" a '[safe-worker]'
  SRC_DIR="$T/src" DST_DIR="$T/dst" bash "$CONV" --apply >/dev/null
  sed -i 's/\[safe-worker\]/[safe-worker, unrestricted-worker]/' "$T/dst/a.md"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"drift"* ]]
}

@test "convert --check tolera destino con allowlist vacía si la fuente no la declara" {
  mk_agent "$T/src" a
  SRC_DIR="$T/src" DST_DIR="$T/dst" bash "$CONV" --apply >/dev/null
  mk_agent "$T/dst" a '[]'
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -eq 0 ]
}

@test "convert --apply no sigue symlink de subdirectorio de destino" {
  mkdir -p "$T/src/references" "$T/ext"
  echo fuente > "$T/src/references/r.md"
  echo ajeno > "$T/ext/unrelated.md"
  mk_agent "$T/src" a
  ln -s "$T/ext" "$T/dst/references"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --apply
  [ "$status" -ne 0 ]
  [ -f "$T/ext/unrelated.md" ]
  [ ! -f "$T/ext/r.md" ]
}

@test "convert --check con fuente vacía no declara sincronía" {
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -ne 0 ]
  [[ "$output" != *"in sync"* ]]
}

@test "catalog --check detecta fila obsoleta con igual número de filas" {
  mk_agent "$T/src" real-agent
  cat > "$T/cat.md" <<'EOC'
# Agents Catalog

## Catálogo completo

| Agent | Tier | Description |
|---|---|---|
| stale-agent | mid | x |
EOC
  AGENTS_DIR="$T/src" CATALOG_PATH="$T/cat.md" run bash "$CAT" --check --json
  [ "$status" -eq 1 ]
  [[ "$output" == *'"FAIL"'* ]]
}

@test "catalog --check pasa tras --apply" {
  mk_agent "$T/src" real-agent
  cp docs/rules/domain/agents-catalog.md "$T/cat.md"
  AGENTS_DIR="$T/src" CATALOG_PATH="$T/cat.md" bash "$CAT" --apply >/dev/null
  AGENTS_DIR="$T/src" CATALOG_PATH="$T/cat.md" run bash "$CAT" --check --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"PASS"'* ]]
}

@test "convert --check: allowlist ampliada no se oculta con línea extra en el cuerpo" {
  mk_agent "$T/src" a '[safe-worker]'
  SRC_DIR="$T/src" DST_DIR="$T/dst" bash "$CONV" --apply >/dev/null
  sed -i 's/\[safe-worker\]/[safe-worker, unrestricted-worker]/' "$T/dst/a.md"
  printf '\n  allowlist: [safe-worker]\n' >> "$T/dst/a.md"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -eq 1 ]
  [[ "$output" == *"drift"* ]]
}

@test "convert --check: allowlist ajena añadida en el frontmatter no oculta la ampliación" {
  mk_agent "$T/src" a '[safe-worker]'
  sed -i 's/^  allowlist: \[safe-worker\]$/&\nother:\n  allowlist: [z]/' "$T/src/a.md"
  SRC_DIR="$T/src" DST_DIR="$T/dst" bash "$CONV" --apply >/dev/null
  sed -i '0,/\[safe-worker\]/s/\[safe-worker\]/[safe-worker, unrestricted-worker]/' "$T/dst/a.md"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -eq 1 ]
}

@test "convert --check: fuente con solo subdirectorio y sin agentes no declara sincronía" {
  mkdir -p "$T/src/references" "$T/dst/references"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -ne 0 ]
  [[ "$output" != *"in sync"* ]]
}

@test "convert --check: symlink anidado en subdirectorio destino es deriva" {
  mkdir -p "$T/src/references/sub" "$T/ext" "$T/dst/references"
  echo x > "$T/src/references/sub/f.md"
  echo x > "$T/ext/f.md"
  mk_agent "$T/src" a
  SRC_DIR="$T/src" DST_DIR="$T/dst" bash "$CONV" --apply >/dev/null
  rm -r "$T/dst/references/sub"
  ln -s "$T/ext" "$T/dst/references/sub"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --check
  [ "$status" -eq 1 ]
}

@test "convert --apply: si rsync falla aborta y no cae a cp" {
  mkdir -p "$T/src/references" "$T/dst/references" "$T/bin"
  echo nuevo > "$T/src/references/r.md"
  mk_agent "$T/src" a
  printf '#!/bin/sh\nexit 23\n' > "$T/bin/rsync"
  chmod +x "$T/bin/rsync"
  PATH="$T/bin:$PATH" SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --apply
  [ "$status" -ne 0 ]
  [ ! -f "$T/dst/references/r.md" ]
}

@test "convert --apply con symlink anidado en destino no escribe fuera" {
  mkdir -p "$T/src/references/sub" "$T/ext" "$T/dst/references"
  echo nuevo > "$T/src/references/sub/f.md"
  echo ajeno > "$T/ext/f.md"
  mk_agent "$T/src" a
  ln -s "$T/ext" "$T/dst/references/sub"
  SRC_DIR="$T/src" DST_DIR="$T/dst" run bash "$CONV" --apply
  [ "$(cat "$T/ext/f.md")" = "ajeno" ]
}
