#!/usr/bin/env bats
# Auditoría de mutación de #1704 (d0e86cd13): temporales propios del CHANGELOG en G4
# (scripts/pr-plan-gates.sh) y en scripts/resolve-pr-conflicts.sh.
# Mata los supervivientes de la suite base: limpieza por glob que alcanza temporales ajenos,
# rm sin comillas, fallo de mktemp no comprobado, merge sin abortar o rc 0 al fallar mktemp,
# y nombre de mktemp -u ya ocupado por otro proceso.
# Ref: docs/evidence/mutacion/pr1704-changelog-tmp.md (informe de mutación, 27/27)
# Safety: sandbox propio bajo BATS_TEST_TMPDIR (o QUEMA_TMP_BASE si viene en el entorno);
# nunca toca red ni repos reales.

ROOT_DIR="$BATS_TEST_DIRNAME/.."
GATES="$ROOT_DIR/scripts/pr-plan-gates.sh"
RPC="$ROOT_DIR/scripts/resolve-pr-conflicts.sh"

setup() {
  local base="${QUEMA_TMP_BASE:-$BATS_TEST_TMPDIR}"
  mkdir -p "$base"
  SB=$(mktemp -d "$base/mut.XXXXXX")
  export TMPDIR="$SB/tmp"; mkdir -p "$TMPDIR"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
  REAL_MKTEMP=$(command -v mktemp)
  build_repos
}

teardown() {
  [[ -n "${SB:-}" && -d "$SB" ]] && rm -rf "$SB"
}

build_repos() {
  local o="$SB/origin.git" s="$SB/seed" X
  git init -q --bare -b main "$o"
  git init -q -b main "$s"
  git -C "$s" config user.email t@t; git -C "$s" config user.name t
  printf '# Changelog\n\n## [1.0.0] - base\n\n- base\n\n[1.0.0]: https://example.invalid/releases/v1.0.0\n' > "$s/CHANGELOG.md"
  git -C "$s" add -A; git -C "$s" commit -qm base
  git -C "$s" remote add origin "$o"; git -C "$s" push -q origin main
  for X in A B; do
    git clone -q "$o" "$SB/$X"
    git -C "$SB/$X" config user.email t@t; git -C "$SB/$X" config user.name t
    git -C "$SB/$X" checkout -q -b "feature-$X"
    printf '# Changelog\n\n## [1.0.2] - %s\n\n- entrada-de-%s\n\n## [1.0.0] - base\n\n- base\n\n[1.0.2]: https://example.invalid/compare/v1.0.0...v1.0.2\n[1.0.0]: https://example.invalid/releases/v1.0.0\n' "$X" "$X" > "$SB/$X/CHANGELOG.md"
    git -C "$SB/$X" commit -qam "rama $X"
    git -C "$SB/$X" rev-parse HEAD > "$SB/$X.tip"
  done
  printf '# Changelog\n\n## [1.0.1] - main\n\n- entrada-de-main\n\n## [1.0.0] - base\n\n- base\n\n[1.0.1]: https://example.invalid/compare/v1.0.0...v1.0.1\n[1.0.0]: https://example.invalid/releases/v1.0.0\n' > "$s/CHANGELOG.md"
  git -C "$s" commit -qam main; git -C "$s" push -q origin main
}

run_g4() {  # run_g4 <X>: G4 real (source + g4) en el clon X; salida en $SB/<X>.out
  ( cd "$SB/$1" && STOPPED="" FAILED_FILE="" BRANCH="feature-$1" ROOT="$SB/$1" \
      bash -c 'source "$0"; g4' "$GATES" ) > "$SB/$1.out" 2>&1
}

run_rpc() {  # run_rpc <X>: resolve-pr-conflicts.sh real en el clon X; rc en $SB/<X>.rc
  local rc=0
  RESOLVE_REPO_ROOT="$SB/$1" bash "$RPC" --no-push > "$SB/$1.out" 2>&1 || rc=$?
  echo "$rc" > "$SB/$1.rc"
}

resolved_ok() {  # resolved_ok <X> <Y>: entrada propia y de main, ninguna ajena, sin marcas
  local f="$SB/$1/CHANGELOG.md"
  grep -q "entrada-de-$1" "$f" || { echo "$1 sin entrada propia"; return 1; }
  grep -q entrada-de-main "$f" || { echo "$1 sin entrada de main"; return 1; }
  ! grep -q "entrada-de-$2" "$f" || { echo "$1 con entrada de $2"; return 1; }
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$f" || { echo "$1 con marcas"; return 1; }
}

untouched() {  # untouched <X>: el clon sigue en su punta, sin merge a medias ni marcas
  [ "$(git -C "$SB/$1" rev-parse HEAD)" = "$(cat "$SB/$1.tip")" ] || { echo "$1: HEAD movido"; return 1; }
  ! git -C "$SB/$1" rev-parse -q --verify MERGE_HEAD >/dev/null || { echo "$1: merge a medias"; return 1; }
  ! grep -qE '^(<<<<<<<|=======|>>>>>>>)' "$SB/$1/CHANGELOG.md" || { echo "$1: marcas"; return 1; }
}

plant_sentinels() {  # temporales ajenos en el TMPDIR compartido: uno con nombre de mktemp y otro suelto
  mkdir -p "$TMPDIR/tmp.ajeno00001"; echo vivo > "$TMPDIR/tmp.ajeno00001/dato"
  echo vivo > "$TMPDIR/ajeno.txt"
}

sentinels_alive() {
  [ "$(cat "$TMPDIR/tmp.ajeno00001/dato" 2>/dev/null)" = vivo ] || { echo "centinela tmp.* borrado"; return 1; }
  [ "$(cat "$TMPDIR/ajeno.txt" 2>/dev/null)" = vivo ] || { echo "centinela suelto borrado"; return 1; }
  [ "$(ls -A "$TMPDIR" | sort | paste -sd' ')" = "ajeno.txt tmp.ajeno00001" ] || {
    echo "restos en TMPDIR: $(ls -A "$TMPDIR")"; return 1; }
}

shim_mktemp() {  # shim_mktemp <modo>: falla-con-ruta | ocupado
  mkdir -p "$SB/shim" "$SB/ocupado"; echo vivo > "$SB/ocupado/dato"
  case "$1" in
    falla-con-ruta)  # crea un directorio y lo imprime, pero sale con 1: el rc manda, no la salida
      printf '#!/bin/sh\nd="%s/shim-dir"; mkdir -p "$d"; echo "$d"; exit 1\n' "$SB" > "$SB/shim/mktemp" ;;
    ocupado)         # simula la carrera de -u: el nombre devuelto ya lo ocupa otro proceso
      printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = -u ] && { echo "%s/ocupado"; exit 0; }; done\nexec "%s" "$@"\n' \
        "$SB" "$REAL_MKTEMP" > "$SB/shim/mktemp" ;;
  esac
  chmod +x "$SB/shim/mktemp"
}

# ── Sandbox: sin QUEMA_TMP_BASE no escribe bajo el HOME del operador ───────────────

@test "setup: sin QUEMA_TMP_BASE el sandbox vive bajo BATS_TEST_TMPDIR, nunca bajo HOME" {
  if [ -n "${QUEMA_TMP_BASE:-}" ]; then
    [[ "$SB" == "$QUEMA_TMP_BASE"/* ]]
  else
    [[ "$SB" == "$BATS_TEST_TMPDIR"/* ]]
  fi
}

# ── Seguridad de cabecera: los dos guiones conservan set -uo pipefail ──────────────

@test "safety: pr-plan-gates.sh y resolve-pr-conflicts.sh declaran set -uo pipefail" {
  grep -qE '^set -[eu]*o pipefail' "$GATES"
  grep -qE '^set -[eu]*o pipefail' "$RPC"
}

# ── Gate G6b de pr-plan: este fichero certifica en el auditor (≥80) ────────────────

@test "auditor: este fichero certifica en scripts/test-auditor.sh con total >= 80 (gate G6b)" {
  run bash "$ROOT_DIR/scripts/test-auditor.sh" "$BATS_TEST_FILENAME"
  [ "$status" -eq 0 ]
  local total
  total=$(printf '%s\n' "$output" | python3 -c 'import json,sys; print(json.load(sys.stdin)["total"])')
  [ "$total" -ge 80 ]
}

# ── Centinela: dos ejecuciones simultáneas con el mismo TMPDIR propio ─────────────

@test "G4: dos ejecuciones simultáneas no borran temporales ajenos del TMPDIR y no dejan restos" {
  plant_sentinels
  run_g4 A & local pa=$!
  run_g4 B & local pb=$!
  wait "$pa" "$pb"
  resolved_ok A B
  resolved_ok B A
  sentinels_alive
}

@test "resolve-pr-conflicts: dos ejecuciones simultáneas no borran temporales ajenos y no dejan restos" {
  plant_sentinels
  run_rpc A & local pa=$!
  run_rpc B & local pb=$!
  wait "$pa" "$pb"
  [ "$(cat "$SB/A.rc")" = 0 ] && [ "$(cat "$SB/B.rc")" = 0 ]
  resolved_ok A B
  resolved_ok B A
  sentinels_alive
}

# ── TMPDIR con espacio: la limpieza borra solo su directorio ───────────────────────

@test "edge boundary G4: con TMPDIR con espacio, la limpieza no borra el prefijo partido ni deja restos" {
  mkdir -p "$SB/t"; echo vivo > "$SB/t/dato"
  export TMPDIR="$SB/t mp"; mkdir -p "$TMPDIR"
  run_g4 A
  resolved_ok A B
  [ "$(cat "$SB/t/dato" 2>/dev/null)" = vivo ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "edge boundary resolve-pr-conflicts: con TMPDIR con espacio, la limpieza no borra el prefijo partido ni deja restos" {
  mkdir -p "$SB/t"; echo vivo > "$SB/t/dato"
  export TMPDIR="$SB/t mp"; mkdir -p "$TMPDIR"
  run_rpc A
  [ "$(cat "$SB/A.rc")" = 0 ]
  resolved_ok A B
  [ "$(cat "$SB/t/dato" 2>/dev/null)" = vivo ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

# ── Fallo de mktemp: el rc manda; aborta el merge y no sigue ───────────────────────

@test "fail G4: mktemp que falla aunque imprima una ruta → FAIL, merge abortado, clon intacto" {
  shim_mktemp falla-con-ruta
  PATH="$SB/shim:$PATH" run_g4 A
  grep -q '^FAIL:' "$SB/A.out"
  untouched A
}

@test "fail resolve-pr-conflicts: mktemp que falla → exit 3, merge abortado, clon intacto" {
  mkdir -p "$SB/shim"; printf '#!/bin/sh\nexit 1\n' > "$SB/shim/mktemp"; chmod +x "$SB/shim/mktemp"
  PATH="$SB/shim:$PATH" run_rpc A
  [ "$(cat "$SB/A.rc")" = 3 ]
  untouched A
}

@test "fail resolve-pr-conflicts: mktemp que falla aunque imprima una ruta → exit 3, merge abortado, clon intacto" {
  shim_mktemp falla-con-ruta
  PATH="$SB/shim:$PATH" run_rpc A
  [ "$(cat "$SB/A.rc")" = 3 ]
  untouched A
}

# ── Ámbito: g4 en la misma shell no pisa variables ni deja trampas al llamador ─────

@test "G4: llamado en la misma shell, no pisa la variable tmpd del llamador ni deja trap RETURN" {
  run bash -c 'cd "$1" || exit 9; STOPPED=""; FAILED_FILE=""; BRANCH=feature-A; ROOT="$1"
    source "$2"; tmpd="del-llamador"; g4 >/dev/null 2>&1
    echo "tmpd=$tmpd"; echo "trap=[$(trap -p RETURN)]"' _ "$SB/A" "$GATES"
  [ "$status" -eq 0 ]
  [[ "$output" == *"tmpd=del-llamador"* ]]
  [[ "$output" == *"trap=[]"* ]]
  resolved_ok A B
}

# ── Nombre ya ocupado (carrera de mktemp -u): nunca usar ni borrar lo de otro ───────

@test "edge boundary reject G4: un directorio ajeno con el nombre que daría mktemp -u sobrevive y el CHANGELOG se resuelve" {
  shim_mktemp ocupado
  PATH="$SB/shim:$PATH" run_g4 A
  resolved_ok A B
  [ "$(cat "$SB/ocupado/dato" 2>/dev/null)" = vivo ]
}

@test "edge boundary reject resolve-pr-conflicts: un directorio ajeno con el nombre que daría mktemp -u sobrevive" {
  shim_mktemp ocupado
  PATH="$SB/shim:$PATH" run_rpc A
  [ "$(cat "$SB/A.rc")" = 0 ]
  resolved_ok A B
  [ "$(cat "$SB/ocupado/dato" 2>/dev/null)" = vivo ]
}
