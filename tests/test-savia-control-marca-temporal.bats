#!/usr/bin/env bats
# SE-498 — la marca de instalación no nace apuntando a un directorio temporal.
#
# Incidente 2026-12-01: la marca del repo real (<git-common-dir>/savia-control/installed)
# quedó con control_dir=/tmp/bats-run-AUwxVq/test/1/control. La marca se resuelve desde
# la ubicación del script (todos los worktrees comparten el git-common-dir) y la primera
# escritura fija el SAVIA_CONTROL_DIR del entorno. Un savia-control.py del checkout real
# lanzado con el SAVIA_CONTROL_DIR de un test fijó ese temporal; al limpiarse /tmp, el
# plano pasó a LOST_STATE con STOP global REVOKED.
#
# Defensa: al crear la marca por primera vez, un control_dir bajo un temporal (TMPDIR,
# /tmp, /var/tmp, BATS_*) sale 2 si el repo no está también bajo un temporal.

load fixtures/savia-control/setup

ORIG_HOME="$HOME"

setup() {
  setup_control
  # Repo fuera de cualquier temporal: bajo ~/.cache de la persona que ejecuta la suite.
  local base="${ORIG_HOME}/.cache"
  case "$(realpath -m "$base")/" in
    /tmp/*|/var/tmp/*) echo "HOME bajo un temporal: no hay dónde crear un repo no temporal" >&2; return 1 ;;
  esac
  mkdir -p "$base"
  OUT="$(mktemp -d "$base/savia-control-marca-temporal.XXXXXX")"
  P="$OUT/repo"
  git init -q -b main "$P"
  mkdir -p "$P/scripts"
  cp "$SRC_ROOT/scripts/savia-control.py" "$SRC_ROOT/scripts/risk-tier.py" "$P/scripts/"
  git -C "$P" add -A && git -C "$P" commit -qm init
}

teardown() { [[ -n "${OUT:-}" && -d "$OUT" ]] && rm -rf "$OUT"; return 0; }

pmarker() { echo "$(git -C "$P" rev-parse --absolute-git-dir)/savia-control/installed"; }
psc() { python3 -I "$P/scripts/savia-control.py" "$@"; }

@test "repo fuera de temporal + SAVIA_CONTROL_DIR de bats: pause sale 2 y no crea marca ni estado" {
  run psc pause --reason fuga
  echo "$output"
  [ "$status" -eq 2 ]
  [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
  [ ! -e "$(pmarker)" ]
  [ ! -e "$SAVIA_CONTROL_DIR/state.json" ]
  [ ! -e "$SAVIA_CONTROL_DIR/control.jsonl" ]
}

@test "repo fuera de temporal + control_dir en /tmp sin variables de bats: revoke y reconcile salen 2" {
  local c="$T/control-sin-bats"
  for op in "revoke --reason fuga" "reconcile"; do
    run env -u BATS_RUN_TMPDIR -u BATS_TMPDIR -u BATS_TEST_TMPDIR -u BATS_FILE_TMPDIR -u BATS_SUITE_TMPDIR \
      SAVIA_CONTROL_DIR="$c" python3 -I "$P/scripts/savia-control.py" $op
    echo "$output"
    [ "$status" -eq 2 ]
    [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
  done
  [ ! -e "$(pmarker)" ]
  [ ! -e "$c/state.json" ]
}

@test "repo fuera de temporal + control_dir bajo un TMPDIR propio: sale 2" {
  mkdir -p "$OUT/tmp-propio"
  run env TMPDIR="$OUT/tmp-propio" SAVIA_CONTROL_DIR="$OUT/tmp-propio/control" \
    python3 -I "$P/scripts/savia-control.py" pause --reason fuga
  echo "$output"
  [ "$status" -eq 2 ]
  [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
  [ ! -e "$(pmarker)" ]
}

@test "repo fuera de temporal + HOME temporal sin SAVIA_CONTROL_DIR: el destino por defecto también se rechaza" {
  run env -u SAVIA_CONTROL_DIR python3 -I "$P/scripts/savia-control.py" pause --reason fuga
  echo "$output"
  [ "$status" -eq 2 ]
  [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
  [ ! -e "$(pmarker)" ]
}

@test "negativo: repo de test bajo /tmp con control_dir bajo /tmp sigue funcionando y fija la marca" {
  run sc pause --reason ok
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(jget "$(git -C "$R" rev-parse --absolute-git-dir)/savia-control/installed" 'd["control_dir"]')" = "$(realpath "$SAVIA_CONTROL_DIR")" ]
}

@test "negativo: repo fuera de temporal con control_dir fuera de temporal funciona" {
  run env SAVIA_CONTROL_DIR="$OUT/control" python3 -I "$P/scripts/savia-control.py" pause --reason ok
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(jget "$(pmarker)" 'd["control_dir"]')" = "$(realpath "$OUT/control")" ]
  run env SAVIA_CONTROL_DIR="$OUT/control" python3 -I "$P/scripts/savia-control.py" check --executor a
  [ "$status" -eq 6 ]
}

@test "negativo: check sin marca no escribe nada y no se ve afectado por la defensa" {
  run psc check --executor a
  echo "$output"
  [ "$status" -eq 0 ]
  [ ! -e "$(pmarker)" ]
}

@test "repo fuera de temporal + worktree suyo bajo un temporal: la defensa decide por el git-common-dir y sale 2 sin marca" {
  mkdir -p "$OUT/tmp-propio"
  local wt="$OUT/tmp-propio/wt"
  git -C "$P" worktree add -q -b wt-temporal "$wt"
  [ -f "$wt/scripts/savia-control.py" ]
  run env TMPDIR="$OUT/tmp-propio" SAVIA_CONTROL_DIR="$OUT/tmp-propio/c2" \
    python3 -I "$wt/scripts/savia-control.py" pause --reason fuga
  echo "$output"
  [ "$status" -eq 2 ]
  [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
  [ ! -e "$(pmarker)" ]
  [ ! -e "$OUT/tmp-propio/c2/state.json" ]
}

# Revisión Codex #1775 P2: una raíz temporal amplia puesta por entorno (TMPDIR=/) hacía temporal al repo y evitaba el rechazo.
@test "repo fuera de temporal + TMPDIR=/ (o un ancestro del HOME): la defensa sigue rechazando con 2 y sin marca" {
  local broad
  for broad in / "$(dirname "$ORIG_HOME")" "$ORIG_HOME"; do
    run env TMPDIR="$broad" BATS_TMPDIR="$broad" SAVIA_CONTROL_DIR="/tmp/savia-control-amplia-$$/control" \
      python3 -I "$P/scripts/savia-control.py" pause --reason fuga
    echo "TMPDIR=$broad -> $status $output"
    [ "$status" -eq 2 ]
    [[ "$output" == *CONTROL_DIR_TEMPORARY* ]]
    [ ! -e "$(pmarker)" ]
  done
}

# Revisión Codex #1775 P2: un TMPDIR que es ancestro del repo y está fuera del HOME hacía temporal al repo y a su
# control_dir; solo es temporal un directorio bajo TMPDIR que no contiene el repo.
@test "repo fuera de temporal + TMPDIR ancestro del repo y fuera del HOME: el repo no es temporal y sale 2 sin marca" {
  local base mk
  base="$(mktemp -d /dev/shm/savia-control-ancestro.XXXXXX)" || skip "sin /dev/shm"
  case "$(realpath "$base")" in "$(realpath "$ORIG_HOME")"/*) rm -rf "$base"; skip "/dev/shm bajo el HOME" ;; esac
  mkdir -p "$base/a"
  git init -q -b main "$base/a/repo"
  mkdir -p "$base/a/repo/scripts"
  cp "$SRC_ROOT/scripts/savia-control.py" "$SRC_ROOT/scripts/risk-tier.py" "$base/a/repo/scripts/"
  git -C "$base/a/repo" add -A
  git -C "$base/a/repo" commit -qm init
  mk="$(git -C "$base/a/repo" rev-parse --absolute-git-dir)/savia-control/installed"
  local cd bad=0 had=0
  # Dos control_dir: uno hermano del repo bajo el TMPDIR ancestro (temporal: cuelga de TMPDIR y no contiene el repo)
  # y otro bajo /tmp. En ambos la orden sale 2 y no fija marca.
  for cd in "$base/a/control" "/tmp/savia-control-ancestro-$$/control"; do
    run env TMPDIR="$base/a" BATS_TMPDIR="$base/a" SAVIA_CONTROL_DIR="$cd" \
      python3 -I "$base/a/repo/scripts/savia-control.py" pause --reason fuga
    echo "control_dir=$cd -> $status $output"
    if [ "$status" -ne 2 ] || [[ "$output" != *CONTROL_DIR_TEMPORARY* ]]; then bad=1; fi
    if [ -e "$mk" ]; then had=1; fi
  done
  rm -rf "$base"
  [ "$bad" -eq 0 ]
  [ "$had" -eq 0 ]
}
