#!/usr/bin/env bats
# pre-commit-review.sh: la caché de PASSED no puede cruzar rutas ni fiarse de
# marcadores que no nombran el fichero. Requiere el parche
# parches/court-review-hook-cache-ruta.patch aplicado sobre .claude/hooks/.

HOOK="$BATS_TEST_DIRNAME/../.claude/hooks/pre-commit-review.sh"

setup() {
  W="$BATS_TEST_TMPDIR/w"
  mkdir -p "$W/docs/rules/domain"
  echo "# reglas" > "$W/docs/rules/domain/code-review-rules.md"
  git -C "$W" init -q
  export CLAUDE_PROJECT_DIR="$W"
}

_hook() { run bash -c "cd '$W' && bash '$HOOK' 2>&1"; }

@test "mismo contenido en ruta de producción no hereda el PASSED de un test" {
  printf 'print("x")\n' > "$W/a_test.py"
  git -C "$W" add a_test.py
  _hook
  [[ "$output" == *"STATUS: PASSED"* ]]
  printf 'print("x")\n' > "$W/prod.py"
  git -C "$W" add prod.py
  _hook
  [[ "$output" == *"Debug statements detectados en prod.py"* ]]
  [[ "$output" == *"STATUS: FAILED"* ]]
}

@test "un marcador vacío no cuenta como cache hit" {
  printf 'x = 1\n' > "$W/ok.py"
  git -C "$W" add ok.py
  _hook
  [[ "$output" == *"(0 cached)"* ]]
  for m in "$W"/output/.review-cache/*.passed; do : > "$m"; done
  _hook
  [[ "$output" == *"(0 cached)"* ]]
}

@test "un marcador legítimo sigue siendo cache hit" {
  printf 'x = 1\n' > "$W/ok.py"
  git -C "$W" add ok.py
  _hook
  _hook
  [[ "$output" == *"(1 cached)"* ]]
}
