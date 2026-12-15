#!/usr/bin/env bats
# Auditoría externa del índice de Savia (Codex, aud4): reconstrucción vacía,
# escritura a través de enlaces simbólicos, verificación sin integridad y
# sincronización de memoria que devuelve éxito aunque falle el guardado.
# Todo en un directorio temporal; sin red.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q --bare -b main "$T/origin.git"
  git clone -q "$T/origin.git" "$T/clone" 2>/dev/null
  cd "$T/clone"
  git checkout -q -b main 2>/dev/null || true
  echo init > README.md
  git add . && git commit -q -m init && git push -q origin main
  _branch user/alice "profile.md" $'# Alice\nrole: Admin'
  _branch user/bob "profile.md" $'# Bob\nrole: Dev'
  _branch team/backend "team.md" $'# Backend\n@alice\n@bob'
  _file user/alice "inbox/unread/m1.md" "x"
  _file user/alice "flow/timesheet/2026-03.md" "h"
  git fetch -q origin
}

teardown() { rm -rf "$T"; }

_branch() {
  local b="$1" f="$2" c="$3"
  git checkout -q --orphan "$b"
  git rm -rfq . 2>/dev/null || true
  mkdir -p "$(dirname "$f")"; printf '%s\n' "$c" > "$f"
  git add -- "$f" && git commit -q -m "init $b" && git push -q origin "$b"
  git checkout -q -f main
}

_file() {
  git checkout -q "$1"
  mkdir -p "$(dirname "$2")"; printf '%s\n' "$3" > "$2"
  git add -- "$2" && git commit -q -m "add $2" && git push -q origin "$1"
  git checkout -q -f main
}

_idx() { git -C "$T/clone" show "origin/main:.savia-index/$1.idx"; }

@test "rebuild profiles: conserva una fila por usuario (no solo cabecera)" {
  run bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" profiles
  [ "$status" -eq 0 ]
  run _idx profiles
  [[ "$output" == *$'alice\tuser/alice\tAdmin'* ]]
  [[ "$output" == *$'bob\tuser/bob\tDev'* ]]
}

@test "rebuild teams: conserva la fila del equipo" {
  run bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" teams
  [ "$status" -eq 0 ]
  run _idx teams
  [[ "$output" == *$'backend\t2\tteam/backend'* ]]
}

@test "rebuild inboxes: conserva las filas y el recuento" {
  run bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" inboxes
  [ "$status" -eq 0 ]
  run _idx inboxes
  [[ "$output" == *"alice"* ]]
  [[ "$output" == *"bob"* ]]
}

@test "rebuild timesheets: conserva el fichero del mes (bucle anidado)" {
  run bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" timesheets
  [ "$status" -eq 0 ]
  run _idx timesheets
  [[ "$output" == *$'alice\t2026-03\t'* ]]
}

@test "rebuild all reconstruye los cuatro índices con filas" {
  run bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" all
  [ "$status" -eq 0 ]
  for i in profiles teams inboxes timesheets; do
    n="$(_idx $i | tail -n +2 | wc -l)"
    [ "$n" -ge 1 ]
  done
}

@test "verify detecta un índice incompleto respecto a las ramas fuente" {
  bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" profiles
  bash -c "source '$ROOT/scripts/savia-branch.sh'; do_write '$T/clone' main .savia-index/profiles.idx 'handle	path	role	last_update' 'vaciar'"
  run bash "$ROOT/scripts/savia-index.sh" verify "$T/clone" profiles
  [ "$status" -ne 0 ]
  [[ "$output" == *"INCOMPLETE"* ]]
}

@test "verify acepta un índice completo" {
  bash "$ROOT/scripts/savia-index.sh" rebuild "$T/clone" profiles
  run bash "$ROOT/scripts/savia-index.sh" verify "$T/clone" profiles
  [ "$status" -eq 0 ]
  [[ "$output" == *"entries=2"* ]]
}

@test "do_write rechaza escribir a través de un enlace simbólico del repo" {
  mkdir -p "$T/fuera"
  git -C "$T/clone" checkout -q main
  ln -s "$T/fuera" "$T/clone/.savia-index"
  git -C "$T/clone" add .savia-index
  git -C "$T/clone" commit -q -m "enlace" && git -C "$T/clone" push -q origin main
  run bash -c "source '$ROOT/scripts/savia-branch.sh'; do_write '$T/clone' main .savia-index/profiles.idx contenido 'x'"
  [ "$status" -ne 0 ]
  [ ! -e "$T/fuera/profiles.idx" ]
}

@test "do_write rechaza un enlace en el último componente" {
  mkdir -p "$T/fuera"; : > "$T/fuera/objetivo"
  git -C "$T/clone" checkout -q main
  mkdir -p "$T/clone/.savia-index"
  ln -s "$T/fuera/objetivo" "$T/clone/.savia-index/profiles.idx"
  git -C "$T/clone" add .savia-index
  git -C "$T/clone" commit -q -m "enlace" && git -C "$T/clone" push -q origin main
  run bash -c "source '$ROOT/scripts/savia-branch.sh'; do_write '$T/clone' main .savia-index/profiles.idx contenido 'x'"
  [ "$status" -ne 0 ]
  [ ! -s "$T/fuera/objetivo" ]
}

@test "memory-sync-index devuelve error si falla el guardado" {
  M="$T/mem"; mkdir -p "$M"
  printf -- '---\nname: n\ntype: user\ndescription: d\n---\ncuerpo\n' > "$M/a.md"
  S="$T/s"; mkdir -p "$S"; cp "$ROOT/scripts/memory-sync-index.sh" "$S/"
  printf '#!/bin/bash\nexit 1\n' > "$S/memory-store.sh"
  run bash "$S/memory-sync-index.sh" "$M"
  [ "$status" -ne 0 ]
  [[ "$output" == *"1 errors"* ]]
}

@test "memory-sync-index: fallo del rebuild vectorial no se confunde con dependencias ausentes" {
  M="$T/mem"; mkdir -p "$M"
  S="$T/s"; mkdir -p "$S"; cp "$ROOT/scripts/memory-sync-index.sh" "$S/"
  printf '#!/bin/bash\nexit 0\n' > "$S/memory-store.sh"
  printf 'import sys; sys.exit(3)\n' > "$S/memory-vector.py"
  printf '#!/bin/bash\n[ "$1" = "-c" ] && exit 0\nexit 3\n' > "$T/py"; chmod +x "$T/py"
  SAVIA_MEMORY_PYTHON="$T/py" run bash "$S/memory-sync-index.sh" "$M"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Vector deps not available"* ]]
}
