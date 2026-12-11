#!/usr/bin/env bats
# learning-proposal.sh: --id no puede formar rutas fuera del directorio de salida
# (hallazgo P1 de la auditoría externa sobre main bc04e00).

set -uo pipefail

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  LP="$REPO_ROOT/scripts/learning-proposal.sh"
  TMPD="$(mktemp -d -t lp-id-XXXXXX)"
  printf 'evidencia de prueba\n' > "$TMPD/ev.md"
  mkdir -p "$TMPD/base/docs/learning-proposals"
  export SCL_GRAPH_INDEX="$TMPD/graph.jsonl"
}

teardown() {
  [[ -n "${TMPD:-}" && -d "$TMPD" ]] && find "$TMPD" -mindepth 1 -delete && rmdir "$TMPD"
}

crear() {
  bash "$LP" --origin "origen" --evidence "$TMPD/ev.md" --diagnosis "diag" \
    --change "cambio" --target criterio \
    --output-dir "$TMPD/base/docs/learning-proposals" "$@"
}

@test "id con ../ no escribe fuera del directorio de salida (reproducción del informe)" {
  mkdir -p "$TMPD/base/.claude/profiles"
  run crear --id "../../.claude/profiles/savia"
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/base/.claude/profiles/savia.md" ]
}

@test "id con separador o caracteres fuera de la lista blanca es error de uso" {
  for bad in "a/b" "/abs" ".." "a..b" "x y" 'a$b' "" ".oculto"; do
    run crear --id "$bad"
    [ "$status" -eq 2 ]
  done
  [ -z "$(ls "$TMPD/base/docs/learning-proposals")" ]
}

@test "id válido sigue funcionando y queda dentro del directorio" {
  run crear --id "LP-20261211-abc.1_x"
  [ "$status" -eq 0 ]
  [ -f "$TMPD/base/docs/learning-proposals/LP-20261211-abc.1_x.md" ]
}

@test "--id sin valor al final es error de uso y no se cuelga (P1-1)" {
  run timeout 5 bash "$LP" --origin "origen" --evidence "$TMPD/ev.md" --diagnosis "diag" \
    --change "cambio" --target criterio \
    --output-dir "$TMPD/base/docs/learning-proposals" --id
  [ "$status" -eq 2 ]
  [ -z "$(ls "$TMPD/base/docs/learning-proposals")" ]
}

@test "id que es enlace simbólico hacia otra propuesta del mismo directorio no la sobrescribe (P2-1)" {
  d="$TMPD/base/docs/learning-proposals"
  printf 'original\n' > "$d/otra.md"
  ln -s "$d/otra.md" "$d/LP-enlace.md"
  run crear --id "LP-enlace"
  [ "$status" -eq 2 ]
  [ "$(cat "$d/otra.md")" = "original" ]
}

@test "id que es enlace simbólico preexistente hacia fuera no se escribe" {
  ln -s "$TMPD/fuera.md" "$TMPD/base/docs/learning-proposals/LP-enlace.md"
  run crear --id "LP-enlace"
  [ "$status" -eq 2 ]
  [ ! -e "$TMPD/fuera.md" ]
}
