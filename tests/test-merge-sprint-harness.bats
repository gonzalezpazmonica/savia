#!/usr/bin/env bats
# Ref: revisión r1 de fix1787-r11 (P1-1) — las pruebas de la lógica de fusión de merge-sprint usan una COPIA sin guardas
# (tests/helpers/merge-sprint-unguarded.bash); el guion real sigue negándose a fusionar con cualquier modo de prueba.

load helpers/merge-sprint-unguarded

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  mkdir -p "$TMPDIR_T/bin"; printf '#!/usr/bin/env bash\nexit 1\n' > "$TMPDIR_T/bin/gh"; chmod +x "$TMPDIR_T/bin/gh"
  export GH="$TMPDIR_T/bin/gh"
}
teardown() { rm -rf "$TMPDIR_T"; }

@test "arnés: la copia difiere del guion real solo en las dos guardas" {
  ms_unguarded_root "$TMPDIR_T/u"
  run diff scripts/merge-sprint.sh "$TMPDIR_T/u/scripts/merge-sprint.sh"
  [ "$(grep -c '^<' <<<"$output")" -eq 2 ]
  [ "$(grep -c '^>' <<<"$output")" -eq 0 ]
  [[ "$output" == *"modo de prueba no puede fusionar"* ]]
}

@test "arnés: la copia llega más allá de la guarda con modo 2; el guion real se niega" {
  ms_unguarded_root "$TMPDIR_T/u"
  run bash "$TMPDIR_T/u/scripts/merge-sprint.sh" run
  [[ "$output" != *"modo de prueba no puede fusionar"* ]]
  [[ "$output" == *"sin manifiesto"* ]]
  run bash scripts/merge-sprint.sh run
  [ "$status" -eq 3 ]
  [[ "$output" == *"modo de prueba no puede fusionar"* ]]
}

@test "arnés: la copia no vive en el repo y reutiliza el resto de scripts por enlace" {
  ms_unguarded_root "$TMPDIR_T/u"
  [[ "$MS_UNGUARDED/" == "$TMPDIR_T"/* ]]
  [ -L "$TMPDIR_T/u/scripts/risk-tier.py" ]
  [ ! -L "$TMPDIR_T/u/scripts/merge-sprint.sh" ]
}

@test "arnés: falla en voz alta si el guion cambia el número de guardas (3 o 1)" {
  mkdir -p "$TMPDIR_T/fake/scripts" "$TMPDIR_T/fake/config"
  g='  [[ -z "${MERGE_SPRINT_TEST_MODE:-}" || "${MERGE_SPRINT_TEST_MODE}" == 0 ]] || die "modo de prueba no puede fusionar" 3'
  { cat scripts/merge-sprint.sh; echo "$g"; } > "$TMPDIR_T/fake/scripts/merge-sprint.sh"
  cd "$TMPDIR_T/fake"
  run ms_unguarded_root "$TMPDIR_T/u3"
  [ "$status" -ne 0 ]; [[ "$output" == *"hay 3"* ]]
  grep -v 'modo de prueba no puede fusionar' "$BATS_TEST_DIRNAME/../scripts/merge-sprint.sh" > "$TMPDIR_T/fake/scripts/merge-sprint.sh"
  run ms_unguarded_root "$TMPDIR_T/u0"
  [ "$status" -ne 0 ]; [[ "$output" == *"hay 0"* ]]
}

@test "arnés: llamarlo dos veces sobre el mismo destino no falla (fresh_env repetido en una prueba)" {
  ms_unguarded_root "$TMPDIR_T/u"
  ms_unguarded_root "$TMPDIR_T/u"
  [ -x "$TMPDIR_T/u/scripts/merge-sprint.sh" ]
}
