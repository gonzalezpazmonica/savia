#!/usr/bin/env bats
# Carrera de CHANGELOG sobre rutas fijas en /tmp (barrido de rutas, hallazgo 4, P2 TOCTOU).
# pr-plan-gates.sh (G4) usaba /tmp/_cl_{base,new}.md y resolve-pr-conflicts.sh /tmp/changelog-*.md:
# dos trabajadores en paralelo se copiaban el CHANGELOG del otro. Aquí se ejecuta el código real
# (g4 cargado con source y el guion entero), en N iteraciones concurrentes sobre dos clones.
# Safety: sandbox propio bajo ~/.cache/quema-tmp (o BATS_TEST_TMPDIR); nunca toca red ni repos reales.

N=30
ROOT_DIR="$BATS_TEST_DIRNAME/.."

setup() {
  local base="${QUEMA_TMP_BASE:-$HOME/.cache/quema-tmp/seg-fix-tmp-changelog}"
  mkdir -p "$base" 2>/dev/null || base="$BATS_TEST_TMPDIR"
  SB=$(mktemp -d "$base/race.XXXXXX")
  export TMPDIR="$SB/tmp"; mkdir -p "$TMPDIR"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  build_repos
}

teardown() {
  [[ -n "${SB:-}" && -d "$SB" ]] && rm -rf "$SB"
}

cl_main() {
  printf '# Changelog\n\n## [1.0.1] - main\n\n- entrada-de-main\n\n## [1.0.0] - base\n\n- base\n\n[1.0.1]: https://example.invalid/compare/v1.0.0...v1.0.1\n[1.0.0]: https://example.invalid/releases/v1.0.0\n'
}
cl_branch() {  # cl_branch <X>
  printf '# Changelog\n\n## [1.0.2] - %s\n\n- entrada-de-%s\n\n## [1.0.0] - base\n\n- base\n\n[1.0.2]: https://example.invalid/compare/v1.0.0...v1.0.2\n[1.0.0]: https://example.invalid/releases/v1.0.0\n' "$1" "$1"
}

build_repos() {
  local o="$SB/origin.git" s="$SB/seed"
  git init -q --bare -b main "$o"
  git init -q -b main "$s"
  git -C "$s" config user.email t@t; git -C "$s" config user.name t
  printf '# Changelog\n\n## [1.0.0] - base\n\n- base\n\n[1.0.0]: https://example.invalid/releases/v1.0.0\n' > "$s/CHANGELOG.md"
  echo base > "$s/a.txt"
  git -C "$s" add -A; git -C "$s" commit -qm base
  git -C "$s" remote add origin "$o"; git -C "$s" push -q origin main
  local X
  for X in A B; do
    git clone -q "$o" "$SB/$X"
    git -C "$SB/$X" config user.email t@t; git -C "$SB/$X" config user.name t
    git -C "$SB/$X" checkout -q -b "feature-$X"
    cl_branch "$X" > "$SB/$X/CHANGELOG.md"
    git -C "$SB/$X" commit -qam "rama $X"
    git -C "$SB/$X" rev-parse HEAD > "$SB/$X.tip"
  done
  cl_main > "$s/CHANGELOG.md"; git -C "$s" commit -qam main; git -C "$s" push -q origin main
}

reset_clone() {  # reset_clone <X>
  git -C "$SB/$1" merge --abort >/dev/null 2>&1 || true
  git -C "$SB/$1" reset -q --hard "$(cat "$SB/$1.tip")"
}

run_g4() {  # run_g4 <X>: G4 real de pr-plan-gates.sh dentro del clon X
  ( cd "$SB/$1" && STOPPED="" FAILED_FILE="" BRANCH="feature-$1" ROOT="$SB/$1" \
      bash -c 'source "$0"; g4' "$ROOT_DIR/scripts/pr-plan-gates.sh" ) >/dev/null 2>&1
}

run_rpc() {  # run_rpc <X>: resolve-pr-conflicts.sh real sobre el clon X
  RESOLVE_REPO_ROOT="$SB/$1" bash "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" --no-push >/dev/null 2>&1
}

check_clone() {  # check_clone <X> <Y>: suma contaminaciones y marcas en contadores globales
  local f="$SB/$1/CHANGELOG.md"
  grep -q "entrada-de-$2" "$f" && FOREIGN=$((FOREIGN+1))
  grep -q "entrada-de-$1" "$f" || MISSING=$((MISSING+1))
  grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$f" && MARKERS=$((MARKERS+1))
  return 0
}

race() {  # race <runner>
  FOREIGN=0; MARKERS=0; MISSING=0
  local i
  for ((i = 0; i < N; i++)); do
    reset_clone A; reset_clone B
    "$1" A & local pa=$!
    "$1" B & local pb=$!
    wait "$pa" "$pb" || true
    check_clone A B; check_clone B A
  done
  echo "iteraciones=$N changelog_con_entrada_ajena=$FOREIGN con_marcas=$MARKERS sin_entrada_propia=$MISSING"
}

@test "línea base en serie: G4 resuelve el CHANGELOG con la entrada propia y la de main" {
  run_g4 A
  grep -q entrada-de-A "$SB/A/CHANGELOG.md"
  grep -q entrada-de-main "$SB/A/CHANGELOG.md"
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$SB/A/CHANGELOG.md"
}

@test "línea base en serie: resolve-pr-conflicts resuelve el CHANGELOG con la entrada propia y la de main" {
  run_rpc A
  grep -q entrada-de-A "$SB/A/CHANGELOG.md"
  grep -q entrada-de-main "$SB/A/CHANGELOG.md"
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$SB/A/CHANGELOG.md"
}

@test "G4 en paralelo ($N iteraciones, dos clones): cero entradas ajenas y cero marcas de conflicto" {
  race run_g4
  [ "$FOREIGN" -eq 0 ] && [ "$MARKERS" -eq 0 ] && [ "$MISSING" -eq 0 ] || {
    echo "G4: iteraciones=$N ajenas=$FOREIGN marcas=$MARKERS sin_propia=$MISSING"; false; }
}

@test "resolve-pr-conflicts en paralelo ($N iteraciones, dos clones): cero entradas ajenas y cero marcas" {
  race run_rpc
  [ "$FOREIGN" -eq 0 ] && [ "$MARKERS" -eq 0 ] && [ "$MISSING" -eq 0 ] || {
    echo "rpc: iteraciones=$N ajenas=$FOREIGN marcas=$MARKERS sin_propia=$MISSING"; false; }
}

@test "limpieza: tras G4 y resolve-pr-conflicts no queda nada en TMPDIR" {
  run_g4 A
  run_rpc B
  grep -q entrada-de-A "$SB/A/CHANGELOG.md"
  grep -q entrada-de-B "$SB/B/CHANGELOG.md"
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "fail-closed: si mktemp falla, G4 aborta el merge y no deja marcas en el CHANGELOG" {
  mkdir -p "$SB/shim"; printf '#!/bin/sh\nexit 1\n' > "$SB/shim/mktemp"; chmod +x "$SB/shim/mktemp"
  run bash -c 'cd "$1" || exit 9; PATH="$2:$PATH"; STOPPED=""; FAILED_FILE=""; BRANCH=feature-A; ROOT="$1"; source "$3"; g4' \
    _ "$SB/A" "$SB/shim" "$ROOT_DIR/scripts/pr-plan-gates.sh"
  [[ "$output" == *"FAIL:"* ]]
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$SB/A/CHANGELOG.md"
  [ "$(git -C "$SB/A" rev-parse HEAD)" = "$(cat "$SB/A.tip")" ]
}

# L13 (path-contain): un temporal fuera de TMPDIR no se usa ni se borra.
mktemp_fuera() {  # shim de mktemp que devuelve un directorio fuera de TMPDIR
  mkdir -p "$SB/shim" "$SB/fuera"; echo testigo > "$SB/fuera/testigo"
  printf '#!/bin/sh\necho "%s/fuera"\n' "$SB" > "$SB/shim/mktemp"; chmod +x "$SB/shim/mktemp"
}

@test "L13: si el temporal de G4 cae fuera de TMPDIR, falla y no lo borra" {
  mktemp_fuera
  run bash -c 'cd "$1" || exit 9; PATH="$2:$PATH"; STOPPED=""; FAILED_FILE=""; BRANCH=feature-A; ROOT="$1"; source "$3"; g4' \
    _ "$SB/A" "$SB/shim" "$ROOT_DIR/scripts/pr-plan-gates.sh"
  [[ "$output" == *"FAIL:"* ]]
  [ -f "$SB/fuera/testigo" ]
}

@test "L13: si el temporal de resolve-pr-conflicts cae fuera de TMPDIR, sale con 3 y no lo borra" {
  mktemp_fuera
  run env PATH="$SB/shim:$PATH" RESOLVE_REPO_ROOT="$SB/A" bash "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" --no-push
  [ "$status" -eq 3 ]
  [ -f "$SB/fuera/testigo" ]
}

# Sustituye a «desde una copia sin lib/ (como auto-rebase) resuelve el CHANGELOG»: el rediseño
# borra el temporal con safe_rm_rf, así que la copia de auto-rebase incluye lib/path-contain.sh
# (el workflow la copia) y sin ella el resolvedor falla cerrado en vez de borrar sin contención.
@test "L13: resolve-pr-conflicts desde la copia de auto-rebase (con lib/path-contain.sh) resuelve el CHANGELOG" {
  mkdir -p "$SB/copia/scripts/lib"
  cp "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" "$ROOT_DIR/scripts/derived.sh" "$ROOT_DIR/scripts/derived-paths.txt" "$SB/copia/scripts/"
  cp "$ROOT_DIR/scripts/lib/path-contain.sh" "$ROOT_DIR/scripts/lib/safe_rmtree.py" "$SB/copia/scripts/lib/"
  RESOLVE_REPO_ROOT="$SB/A" bash "$SB/copia/scripts/resolve-pr-conflicts.sh" --no-push >/dev/null 2>&1
  grep -q entrada-de-A "$SB/A/CHANGELOG.md"
  grep -q entrada-de-main "$SB/A/CHANGELOG.md"
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$SB/A/CHANGELOG.md"
}

@test "L13: resolve-pr-conflicts sin lib/path-contain.sh falla cerrado (rc 3) y no deja temporal" {
  mkdir -p "$SB/copia/scripts" "$SB/tmpx"
  cp "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" "$ROOT_DIR/scripts/derived.sh" "$ROOT_DIR/scripts/derived-paths.txt" "$SB/copia/scripts/"
  run env TMPDIR="$SB/tmpx" RESOLVE_REPO_ROOT="$SB/A" bash "$SB/copia/scripts/resolve-pr-conflicts.sh" --no-push
  [ "$status" -eq 3 ]
  [[ "$output" == *"path-contain.sh"* ]]
  [ -z "$(ls -A "$SB/tmpx")" ]
}

@test "L13 r1 P2-1: copia con path-contain.sh pero sin safe_rmtree.py falla cerrado (rc 3), lo nombra y no deja temporal" {
  mkdir -p "$SB/copia/scripts/lib" "$SB/tmpx"
  cp "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" "$ROOT_DIR/scripts/derived.sh" "$ROOT_DIR/scripts/derived-paths.txt" "$SB/copia/scripts/"
  cp "$ROOT_DIR/scripts/lib/path-contain.sh" "$SB/copia/scripts/lib/"
  run env TMPDIR="$SB/tmpx" RESOLVE_REPO_ROOT="$SB/A" bash "$SB/copia/scripts/resolve-pr-conflicts.sh" --no-push
  [ "$status" -eq 3 ]
  [[ "$output" == *"safe_rmtree.py"* ]]
  [ -z "$(ls -A "$SB/tmpx")" ]
}

@test "L13: auto-rebase-open-prs.yml copia path-contain.sh y safe_rmtree.py junto al resolvedor" {
  run grep -E 'cp scripts/lib/path-contain\.sh scripts/lib/safe_rmtree\.py "\$RESOLVER_DIR/scripts/lib/"' "$ROOT_DIR/.github/workflows/auto-rebase-open-prs.yml"
  [ "$status" -eq 0 ]
}

@test "L13b: el resolvedor con exactamente los ficheros de lib/ que copia el workflow resuelve el CHANGELOG (rc 0) y no deja temporal" {
  wf="$ROOT_DIR/.github/workflows/auto-rebase-open-prs.yml"
  mkdir -p "$SB/copia/scripts/lib" "$SB/tmpx"
  cp "$ROOT_DIR/scripts/resolve-pr-conflicts.sh" "$ROOT_DIR/scripts/derived.sh" "$ROOT_DIR/scripts/derived-paths.txt" "$SB/copia/scripts/"
  local n=0 f
  for f in $(grep -oE 'cp scripts/lib/[^"]+ "\$RESOLVER_DIR/scripts/lib/"' "$wf" | sed -E 's/^cp //; s/ "\$RESOLVER_DIR.*//'); do
    cp "$ROOT_DIR/$f" "$SB/copia/scripts/lib/"
    n=$((n+1))
  done
  [ "$n" -ge 1 ]
  run env TMPDIR="$SB/tmpx" RESOLVE_REPO_ROOT="$SB/A" bash "$SB/copia/scripts/resolve-pr-conflicts.sh" --no-push
  [ "$status" -eq 0 ]
  grep -q entrada-de-A "$SB/A/CHANGELOG.md"
  grep -q entrada-de-main "$SB/A/CHANGELOG.md"
  [ -z "$(ls -A "$SB/tmpx")" ]
}

@test "ninguno de los dos guiones usa ya rutas fijas /tmp/_cl_ ni /tmp/changelog-" {
  run grep -nE '/tmp/_cl_|/tmp/changelog-' "$ROOT_DIR/scripts/pr-plan-gates.sh" "$ROOT_DIR/scripts/resolve-pr-conflicts.sh"
  [ "$status" -eq 1 ]
}
