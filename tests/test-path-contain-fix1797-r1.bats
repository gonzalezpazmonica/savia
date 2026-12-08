#!/usr/bin/env bats
# tests/test-path-contain-fix1797-r1.bats — revisión r1 de la PR 1797 (HOLD).
# P2-1: el resolvedor exige también scripts/lib/safe_rmtree.py (sin él, safe_rm_rf no borra).
# P2-2: resolve-all-open-prs.sh copia la librería junto al resolvedor.
# P2-3: el lint detecta `rm $'-rf'` y `rm $"-rf"` (comillas ANSI-C / locale de bash).
# P2-4: safe_rm_rf localiza el ayudante aunque la librería se cargue sin barra en la ruta.

REPO="${BATS_TEST_DIRNAME}/.."
LINT="${REPO}/scripts/path-contain-lint.sh"

setup() {
  W="$(mktemp -d)"
  mkdir -p "${W}/repo/scripts"
  : > "${W}/repo/scripts/path-contain.baseline"
}

teardown() {
  [[ -n "${W:-}" && -d "$W" ]] && rm -rf "$W"
}

@test "P2-1: resolve-pr-conflicts con path-contain.sh pero sin safe_rmtree.py falla cerrado (rc 3) y no deja temporal" {
  mkdir -p "$W/copia/scripts/lib" "$W/tmpx"
  cp "$REPO/scripts/resolve-pr-conflicts.sh" "$REPO/scripts/derived.sh" "$REPO/scripts/derived-paths.txt" "$W/copia/scripts/"
  cp "$REPO/scripts/lib/path-contain.sh" "$W/copia/scripts/lib/"
  run env TMPDIR="$W/tmpx" RESOLVE_REPO_ROOT="$W/nada" bash "$W/copia/scripts/resolve-pr-conflicts.sh" --no-push
  [[ "$output" == *"safe_rmtree.py"* ]]
  [ -z "$(ls -A "$W/tmpx")" ]
}

@test "P2-2: resolve-all-open-prs.sh copia lib/path-contain.sh y lib/safe_rmtree.py al directorio del resolvedor" {
  run grep -E 'scripts/lib/path-contain\.sh' "$REPO/scripts/resolve-all-open-prs.sh"
  [ "$status" -eq 0 ]
  run grep -E 'scripts/lib/safe_rmtree\.py' "$REPO/scripts/resolve-all-open-prs.sh"
  [ "$status" -eq 0 ]
}

@test "P2-3: el lint marca rm \$'-rf' con variable" {
  printf '#!/bin/bash\nrm $'"'"'-rf'"'"' "$d"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [ "$status" -ne 0 ]
  [[ "$output" == *"scripts/a.sh"* ]]
}

@test "P2-3: el lint marca rm \$\"-rf\" con variable" {
  printf '#!/bin/bash\nrm $"-rf" "$d"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [ "$status" -ne 0 ]
  [[ "$output" == *"scripts/a.sh"* ]]
}

@test "P2-3: rm \$'-f' (no recursivo) con variable sigue limpio" {
  printf '#!/bin/bash\nrm $'"'"'-f'"'"' "$d"\n' > "${W}/repo/scripts/a.sh"
  run bash "$LINT" --root "${W}/repo"
  [ "$status" -eq 0 ]
}

@test "P2-4: safe_rm_rf cargada sin barra en la ruta borra igual que con ruta completa" {
  mkdir -p "$W/r/a"
  : > "$W/r/a/f"
  run bash -c 'cd "$1/scripts/lib" && source path-contain.sh && safe_rm_rf "$2" "$2/a"' _ "$REPO" "$W/r"
  [ "$status" -eq 0 ]
  [ ! -e "$W/r/a" ]
}

@test "P2-4: safe_rm_rf normaliza a rc 1 cualquier fallo del ayudante" {
  mkdir -p "$W/lib" "$W/r/a"
  cp "$REPO/scripts/lib/path-contain.sh" "$W/lib/"
  printf 'import sys\nsys.exit(2)\n' > "$W/lib/safe_rmtree.py"
  run bash -c 'source "$1/lib/path-contain.sh" && safe_rm_rf "$2" "$2/a"' _ "$W" "$W/r"
  [ "$status" -eq 1 ]
}
