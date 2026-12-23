#!/usr/bin/env bats
# tests/test-school-paths.bats — savia-school no sigue enlaces simbólicos bajo su raíz.
# Ref: .claude/skills/savia-school/references/school-safety-config.md
# Datos sintéticos; HOME, clave y escuela viven en un directorio temporal.

set -uo pipefail

SCRIPT="scripts/savia-school-security.sh"
CORE="scripts/savia-school.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$PWD"
  TMPD="$(mktemp -d)"
  export HOME="$TMPD/home"
  export SCHOOL_BASE="$TMPD/centro"
  export SCHOOL_EXPORT_DIR="$TMPD/export"
  export USER="profe"
  unset SCHOOL_ROOT SCHOOL_KEY_FILE
  ROOT="$SCHOOL_BASE/school-savia"
  OUT="$TMPD/fuera"
  mkdir -p "$HOME" "$SCHOOL_BASE" "$OUT"
}

teardown() {
  chmod -R u+rwX "$TMPD" 2>/dev/null || true
  rm -rf "$TMPD"
  cd /
}

sec() { bash "$REPO/$SCRIPT" "$@"; }
core() { bash "$REPO/$CORE" "$@"; }

school_with() { # alias...
  core setup "IES Sintetico" 1ESO Matematicas >/dev/null
  local a
  for a in "$@"; do core enroll "$a" >/dev/null; done
}

# Mueve $ROOT/$1 fuera de School y deja un enlace en su sitio.
divert() {
  mkdir -p "$OUT/$(dirname "$1")"
  mv "$ROOT/$1" "$OUT/$1"
  ln -s "$OUT/$1" "$ROOT/$1"
}

# Huella de un árbol: tipos, permisos, rutas y contenido.
snap() {
  (cd "$1" && find . -printf '%y %m %p %l\n' | sort && find . -type f -exec sha256sum {} + | sort)
}

# La orden falla y no escribe nada, ni dentro ni fuera de School.
refused() {
  local in_before out_before
  in_before="$(snap "$ROOT")"; out_before="$(snap "$OUT")"
  run "$@"
  [ "$status" -ne 0 ] || { echo "exit 0: $output"; return 1; }
  [ "$(snap "$OUT")" = "$out_before" ] || { echo "cambió fuera: $output"; return 1; }
  [ "$(snap "$ROOT")" = "$in_before" ] || { echo "cambió dentro: $output"; return 1; }
}

# ── Las cuatro rutas de la auditoría ─────────────────────────────────────────

@test "enroll refuses a student folder that is a symlink" {
  school_with
  ln -s "$OUT" "$ROOT/classroom/alumno1"
  refused core enroll alumno1
}

@test "enroll refuses a symlinked classroom" {
  school_with
  divert classroom
  refused core enroll alumno1
}

@test "enroll refuses a symlinked progress.md, even dangling" {
  school_with alumno1
  rm "$ROOT/classroom/alumno1/progress.md"
  ln -s "$OUT/nuevo.md" "$ROOT/classroom/alumno1/progress.md"
  refused core enroll alumno1
}

@test "project-create refuses a symlinked student folder" {
  school_with alumno1
  divert classroom/alumno1
  refused core project-create alumno1 huerto
}

@test "project-create refuses a symlinked projects folder" {
  school_with alumno1
  divert classroom/alumno1/projects
  refused core project-create alumno1 huerto
}

@test "submit refuses a symlinked project folder" {
  school_with alumno1
  core project-create alumno1 huerto >/dev/null
  divert classroom/alumno1/projects/huerto
  refused core submit alumno1 huerto
}

@test "submit refuses a symlinked .submitted marker" {
  school_with alumno1
  core project-create alumno1 huerto >/dev/null
  echo "intacto" > "$OUT/victima"
  ln -s "$OUT/victima" "$ROOT/classroom/alumno1/projects/huerto/.submitted"
  refused core submit alumno1 huerto
}

@test "evaluate refuses a symlinked evaluation folder" {
  school_with alumno1
  ln -s "$OUT" "$ROOT/teacher/evaluations/alumno1"
  refused core evaluate alumno1 huerto 7
}

@test "encrypt-eval refuses a symlinked teacher folder" {
  school_with alumno1
  divert teacher
  refused sec encrypt-eval alumno1 "Nota 7"
}

@test "encrypt-eval refuses a symlinked audit log and stores no evaluation" {
  school_with alumno1
  : > "$OUT/log"
  ln -s "$OUT/log" "$ROOT/.audit.log"
  refused sec encrypt-eval alumno1 "Nota 7"
}

# ── Setup y auditoría ────────────────────────────────────────────────────────

@test "setup refuses a dangling symlinked config" {
  mkdir -p "$ROOT"
  ln -s "$OUT/config" "$ROOT/.school-config.md"
  refused core setup "IES Sintetico" 1ESO Matematicas
}

@test "setup refuses a symlinked teacher folder" {
  mkdir -p "$ROOT"
  ln -s "$OUT" "$ROOT/teacher"
  refused core setup "IES Sintetico" 1ESO Matematicas
}

@test "audit-access refuses a symlinked audit log" {
  school_with alumno1
  : > "$OUT/log"
  ln -s "$OUT/log" "$ROOT/.audit.log"
  refused sec audit-access alumno1 view
}

# ── Lecturas ─────────────────────────────────────────────────────────────────

@test "progress refuses a symlinked progress.md and prints nothing from outside" {
  school_with alumno1
  echo "DATO-DE-FUERA" > "$OUT/ajeno"
  ln -sf "$OUT/ajeno" "$ROOT/classroom/alumno1/progress.md"
  refused core progress alumno1
  [[ "$output" != *"DATO-DE-FUERA"* ]]
}

@test "decrypt-eval refuses a symlinked evaluation folder" {
  school_with alumno1
  sec encrypt-eval alumno1 "Nota 7" >/dev/null
  divert teacher/evaluations/alumno1
  refused sec decrypt-eval alumno1 "$(ls "$ROOT/teacher/evaluations/alumno1/"*.enc)"
  [[ "$output" != *"Nota 7"* ]]
}

@test "verify-role does not trust a symlinked config or student folder" {
  school_with alumno1
  divert .school-config.md
  run sec verify-role profe
  [ "$output" = "unknown" ]
  divert classroom/alumno1
  run sec verify-role alumno1
  [ "$output" = "unknown" ]
}

@test "gdpr-consent refuses a symlinked consent file" {
  school_with alumno1
  : > "$OUT/consent"
  ln -s "$OUT/consent" "$ROOT/classroom/alumno1/.consent"
  refused sec gdpr-consent alumno1
}

@test "check-isolation refuses a symlinked classroom" {
  school_with alumno1
  divert classroom
  refused sec check-isolation alumno1
}

# ── Exportación y olvido ─────────────────────────────────────────────────────

@test "export refuses a symlinked classroom and writes no tarball" {
  school_with alumno1
  divert classroom
  refused core export alumno1
  [ ! -e "$SCHOOL_EXPORT_DIR" ]
}

@test "export refuses a symlinked student folder instead of exporting only the link" {
  school_with alumno1
  divert classroom/alumno1
  refused core export alumno1
  [ ! -e "$SCHOOL_EXPORT_DIR" ]
}

@test "export refuses to write through a symlinked tarball name" {
  school_with alumno1
  mkdir -p "$SCHOOL_EXPORT_DIR"
  echo "intacto" > "$OUT/victima"
  ln -s "$OUT/victima" "$SCHOOL_EXPORT_DIR/gdpr-export-alumno1-$(date +%Y%m%d).tar.gz"
  refused core export alumno1
}

@test "forget refuses a symlinked classroom and deletes nothing outside" {
  school_with alumno1
  divert classroom
  refused core forget alumno1
}

@test "forget refuses a symlinked evaluations folder and keeps both sides" {
  school_with alumno1
  sec encrypt-eval alumno1 "Nota 7" >/dev/null
  divert teacher/evaluations
  refused core forget alumno1
}

@test "forget refuses a student folder that is a symlink" {
  school_with alumno1
  divert classroom/alumno1
  refused core forget alumno1
}

@test "forget removes a link inside the student folder without following it" {
  school_with alumno1
  echo "intacto" > "$OUT/victima"
  ln -s "$OUT" "$ROOT/classroom/alumno1/portfolio/enlace"
  run core forget alumno1
  [ "$status" -eq 0 ]
  [ ! -e "$ROOT/classroom/alumno1" ]
  [ "$(cat "$OUT/victima")" = "intacto" ]
}

# ── La raíz enlazada es configuración válida ─────────────────────────────────

@test "a symlinked School root works for the whole cycle" {
  mkdir -p "$TMPD/disco/school"
  ln -s "$TMPD/disco/school" "$ROOT"
  school_with alumno1
  core project-create alumno1 huerto >/dev/null
  core submit alumno1 huerto >/dev/null
  core evaluate alumno1 huerto 7 >/dev/null
  run sec decrypt-eval alumno1 "$(ls "$ROOT/teacher/evaluations/alumno1/"*.enc)"
  [ "$status" -eq 0 ]
  [ "$output" = "Grade: 7 | Project: huerto" ]
  core progress alumno1 >/dev/null
  core export alumno1 >/dev/null
  run tar tzf "$SCHOOL_EXPORT_DIR/gdpr-export-alumno1-$(date +%Y%m%d).tar.gz"
  [[ "$output" == *"classroom/alumno1/progress.md"* ]]
  core forget alumno1 >/dev/null
  [ ! -e "$TMPD/disco/school/classroom/alumno1" ]
  [ -L "$ROOT" ]
}

# ── Enlaces que no salen de School ───────────────────────────────────────────

@test "enroll, progress and forget refuse a student link that stays inside School" {
  school_with a2
  ln -s a2 "$ROOT/classroom/a3"
  refused core enroll a3
  refused core progress a3
  [[ "$output" != *"# Student: a2"* ]]
  refused core forget a3
}

# ── Límites de la entrada ────────────────────────────────────────────────────

@test "school_path_ok rejects empty, null-root, absolute, traversal and newline paths" {
  school_with alumno1
  run bash -c '
    die() { echo "$*"; exit 1; }
    source "$1/scripts/lib/school-paths.sh"
    school_path_ok "$2" classroom/alumno1 || exit 10
    ! school_path_ok "$2" "" || exit 11
    ! school_path_ok "" classroom || exit 12
    ! school_path_ok "$2" "$2/classroom" || exit 13
    ! school_path_ok "$2" classroom/../teacher || exit 14
    ! school_path_ok "$2" "classroom/alumno1${3}x" || exit 15
  ' _ "$REPO" "$ROOT" $'\n'
  [ "$status" -eq 0 ]
}

@test "encrypt-eval with an empty alias fails and stores nothing" {
  school_with alumno1
  refused sec encrypt-eval "" "Nota 7"
}

@test "export of a nonexistent student writes no tarball and no audit entry" {
  school_with alumno1
  refused core export nadie
  [ ! -e "$SCHOOL_EXPORT_DIR" ]
}

@test "forget of a nonexistent student fails and changes nothing" {
  school_with alumno1
  refused core forget nadie
}
