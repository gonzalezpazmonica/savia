#!/usr/bin/env bats
# Ref: docs/evidence/barridos/20261127-barrido-interpolacion.md (scripts/knowledge-lint.sh:51).
# Con --fix, la referencia huérfana de MEMORY.md (texto que escribe un modelo) entraba en un
# script de sed: «sed -i "\|$ref|d"». Una ref «a|e orden;#» cierra la dirección y ejecuta la orden.
# Tras el arreglo la línea se borra por coincidencia literal y nada se ejecuta.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/knowledge-lint.sh"
  TMPD=$(mktemp -d)
  export MEMORY_DIR="$TMPD/mem"
  mkdir -p "$MEMORY_DIR"
  printf -- '---\nname: buena\n---\nx\n' > "$MEMORY_DIR/buena.md"
}
teardown() { rm -rf "$TMPD"; }

@test "inyección: ref huérfana con |e orden no ejecuta nada con --fix" {
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Mala](a|e touch $TMPD/PWN;#) — huérfana hostil"
  } > "$MEMORY_DIR/MEMORY.md"
  run bash "$SCRIPT" --fix
  [ ! -e "$TMPD/PWN" ]
  ! grep -qF "huérfana hostil" "$MEMORY_DIR/MEMORY.md"
  grep -qF "[Buena](buena.md)" "$MEMORY_DIR/MEMORY.md"
}

@test "inyección: ref con metacaracteres de regex solo borra su propia línea" {
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Otra](buenaXmd) — no es huérfana por regex"
    echo "- [Mala](.*) — huérfana con comodín"
  } > "$MEMORY_DIR/MEMORY.md"
  printf -- '---\nname: o\n---\nx\n' > "$MEMORY_DIR/buenaXmd"
  run bash "$SCRIPT" --fix
  ! grep -qF "huérfana con comodín" "$MEMORY_DIR/MEMORY.md"
  grep -qF "[Buena](buena.md)" "$MEMORY_DIR/MEMORY.md"
  grep -qF "[Otra](buenaXmd)" "$MEMORY_DIR/MEMORY.md"
}

@test "positivo: ref huérfana normal se sigue borrando con --fix" {
  {
    echo "- [Buena](buena.md) — sigue"
    echo "- [Vieja](vieja.md) — ya no existe"
  } > "$MEMORY_DIR/MEMORY.md"
  run bash "$SCRIPT" --fix
  ! grep -qF "vieja.md" "$MEMORY_DIR/MEMORY.md"
  grep -qF "[Buena](buena.md)" "$MEMORY_DIR/MEMORY.md"
}
