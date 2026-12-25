#!/usr/bin/env bats
# Las suites que juzgan todo el repo se ejecutan en cada CI, cambie lo que cambie.
# Hueco medido 2026-12-24: tests/test-lint-aritmetica-sin-uint.bats estaba en rojo en main y la CI de la
# #1847 salió verde, porque la selección por cambios solo ejecutaba la suite si cambiaba ella.
# Lista: scripts/ci-global-suites.txt. La añade scripts/ci-changed-suites.sh.
# Ref: SPEC-055 (puerta de calidad de tests), docs/rules/domain/critical-rules-extended.md (CI).

setup() {
  REPO_SRC="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MANIFEST="$REPO_SRC/scripts/ci-global-suites.txt"
  FIX="$(mktemp -d "${BATS_TMPDIR:-/tmp}/glob.XXXXXX")"
}

teardown() {
  cd /
  rm -rf "$FIX"
}

# Repo de juguete con el selector y la lista reales y un commit en rama.
fixture_repo() {
  cd "$FIX"
  git init -q -b main .
  git config user.email t@example.invalid
  git config user.name t
  git config commit.gpgsign false
  mkdir -p scripts tests/bats
  cp "$REPO_SRC/scripts/ci-changed-suites.sh" scripts/
  cp "$MANIFEST" scripts/ 2>/dev/null || true
  git add -A
  git commit -q -m base
  git checkout -q -b feat
}

commit_all() { git add -A; git commit -q -m cambio; }

# Imprime lo que falta por clasificar en la lista del árbol $1. Nada = todo clasificado.
sin_clasificar() {
  local root="$1" list="$1/scripts/ci-global-suites.txt" f
  [[ -f "$list" ]] || { echo "falta scripts/ci-global-suites.txt"; return 0; }
  # Lints (por nombre) y suites de lint (por nombre): cada uno en una línea global o local.
  while IFS= read -r f; do
    awk -v p="$f" '($1=="global" && ($2==p || $3==p)) || ($1=="local" && $2==p) {found=1} END {exit !found}' "$list" ||
      echo "sin apuntar: $f"
  done < <(git -C "$root" ls-files -co --exclude-standard -- scripts tests |
    grep -E '(^|/)[^/]*lint[^/]*\.(sh|py|bats)$' | grep -v '/fixtures/')
  # Una lista base es de un lint que juzga el repo: necesita su línea global.
  while IFS= read -r f; do
    local p="$f"
    f="${f##*/}"; f="${f%.baseline}"; f="${f%.tsv}"
    awk -v s="$f" -v p="$p" '$1=="global" { n=$3; sub(/.*\//, "", n); sub(/\.(sh|py)$/, "", n); gsub(/_/, "-", n)
      if ($3==p || n==s || n==s "-lint") found=1 } END {exit !found}' "$list" || echo "lista base sin suite global: $f"
  done < <(git -C "$root" ls-files -co --exclude-standard -- 'scripts/*.baseline' 'tests/baselines/lint-*' 'tests/baselines/*.tsv')
}

@test "un cambio en scripts/ selecciona las suites globales sin tocarlas" {
  fixture_repo
  echo 'echo hola' > scripts/nuevo.sh
  commit_all
  run bash scripts/ci-changed-suites.sh --base main --outside-bats
  [ "$status" -eq 0 ]
  for s in test-lint-aritmetica-sin-uint test-lint-tmp-fijo test-lint-dato-en-filtro \
    test-lint-execsync-cadena test-lint-skill-shell-injection test-lint-dato-en-programa \
    test-lint-fail-open test-lint-regexp-dinamico test-lint-gate-codigo-pr test-ci-global-suites; do
    grep -qx "tests/$s.bats" <<< "$output"
  done
}

@test "las globales de tests/bats/ salen sin --outside-bats y no con él" {
  fixture_repo
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  grep -qx 'tests/bats/se535-ac6-skills-externas.bats' <<< "$output"
  run bash scripts/ci-changed-suites.sh --base main --outside-bats
  ! grep -q '^tests/bats/' <<< "$output"
}

@test "una global tocada por la PR sale una sola vez" {
  fixture_repo
  echo '#!/usr/bin/env bats' > tests/test-lint-tmp-fijo.bats
  commit_all
  run bash scripts/ci-changed-suites.sh --base main
  [ "$(grep -cx 'tests/test-lint-tmp-fijo.bats' <<< "$output")" -eq 1 ]
}

@test "borrar la lista en una rama falla en cerrado" {
  fixture_repo
  git rm -q scripts/ci-global-suites.txt
  git commit -q -m sin-lista
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -ne 0 ]
}

@test "una línea mal formada en la lista falla en cerrado" {
  fixture_repo
  echo 'gobal tests/x.bats' >> scripts/ci-global-suites.txt
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -ne 0 ]
}

@test "el selector es estricto (set -euo pipefail)" {
  grep -q '^set -euo pipefail' "$REPO_SRC/scripts/ci-changed-suites.sh"
}

@test "boundary: la última línea sin salto final también cuenta" {
  fixture_repo
  printf 'global tests/test-ultima.bats -' > scripts/ci-global-suites.txt
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ "$output" = "tests/test-ultima.bats" ]
}

@test "empty: lista vacía o solo comentarios no añade nada" {
  fixture_repo
  printf '# nada\n\n' > scripts/ci-global-suites.txt
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "nonexistent: una global que no existe sale igual y ci-run-suites la da por fallo" {
  fixture_repo
  cp "$REPO_SRC/scripts/ci-run-suites.sh" scripts/
  echo 'global tests/test-fantasma.bats -' > scripts/ci-global-suites.txt
  run bash scripts/ci-changed-suites.sh --base main
  [ "$output" = "tests/test-fantasma.bats" ]
  run bash scripts/ci-run-suites.sh "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"AUSENTE"* ]]
}

@test "invalid: «global» sin suite falla en cerrado" {
  fixture_repo
  echo 'global' > scripts/ci-global-suites.txt
  run bash scripts/ci-changed-suites.sh --base main
  [ "$status" -eq 2 ]
  [[ "$output" == *"sin suite"* ]]
}

@test "repo real: cada suite global existe" {
  while read -r kind suite _; do
    [[ "$kind" != global ]] || [ -f "$REPO_SRC/$suite" ] || { echo "no existe: $suite"; false; }
  done < "$MANIFEST"
}

@test "repo real: ningún lint ni lista base queda sin clasificar" {
  run sin_clasificar "$REPO_SRC"
  echo "$output"
  [ -z "$output" ]
}

@test "repo real: las suites que barren el árbol real son globales" {
  for s in test-vi-enmiendas-20261201 test-gates-basura-bloquea test-check-pinned-installs test-se442-alertas-medias; do
    awk -v p="tests/$s.bats" '$1=="global" && $2==p {f=1} END {exit !f}' "$MANIFEST" || { echo "no es global: $s"; false; }
  done
}

@test "una lista base .tsv de tests/baselines sin suite global falla; apuntada por su ruta, pasa" {
  fixture_repo
  mkdir -p tests/baselines
  : > tests/baselines/barrido-permite.tsv
  : > scripts/ci-global-suites.txt
  run sin_clasificar "$FIX"
  [[ "$output" == *"lista base sin suite global: barrido-permite"* ]]
  echo 'global tests/test-barrido.bats tests/baselines/barrido-permite.tsv' > scripts/ci-global-suites.txt
  run sin_clasificar "$FIX"
  [ -z "$output" ]
}

@test "repo real: ninguna suite global repite el barrido entero de ci-extended-checks (ya corre en cada CI)" {
  run awk '$1=="global" {print $2}' "$MANIFEST"
  [ -n "$output" ]
  while read -r s; do
    ! grep -HnE 'bash "\$[A-Za-z_]+/scripts/ci-extended-checks\.sh"' "$REPO_SRC/$s" || false
  done <<< "$output"
}

@test "un lint nuevo sin apuntar hace fallar la clasificación (script, suite y lista base)" {
  fixture_repo
  : > scripts/ci-global-suites.txt
  : > scripts/lint-nuevo.sh
  : > tests/test-lint-nuevo.bats
  : > scripts/barrido.baseline
  run sin_clasificar "$FIX"
  [[ "$output" == *"sin apuntar: scripts/lint-nuevo.sh"* ]]
  [[ "$output" == *"sin apuntar: tests/test-lint-nuevo.bats"* ]]
  [[ "$output" == *"lista base sin suite global: barrido"* ]]
}
