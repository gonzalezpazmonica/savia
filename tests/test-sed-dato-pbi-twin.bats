#!/usr/bin/env bats
# tests/test-sed-dato-pbi-twin.bats
# Clase L4 (dato dentro del programa sed): backlog-pbi-crud.sh,
# twin-anonymize.sh y loop-budget-check.sh sustituyen texto literal y validan
# los enteros antes de escribir. Todo ocurre en un directorio temporal.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"

setup() {
  D="$(mktemp -d "${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}/sed-dato.XXXXXX")"
  # Copia mínima para backlog-pbi-crud.sh (ROOT = dirname del guion + /..)
  B="$D/ws"
  mkdir -p "$B/scripts" "$B/.claude/templates/backlog" "$B/projects/p/backlog/pbi"
  cp "$REPO_ROOT/scripts/backlog-pbi-crud.sh" "$REPO_ROOT/scripts/backlog-resolver.sh" "$B/scripts/"
  cp "$REPO_ROOT/.claude/templates/backlog/pbi-template.md" "$B/.claude/templates/backlog/"
  printf 'project: p\nid_counter: 0\n' > "$B/projects/p/backlog/_config.yaml"
  PBI="$B/scripts/backlog-pbi-crud.sh"
  PBIDIR="$B/projects/p/backlog/pbi"
}

teardown() {
  rm -rf "$D"
}

pbi_create() { echo '' | bash "$PBI" create --project p "$@"; }
pbi_file() { ls "$PBIDIR"/PBI-*.md | head -1; }

# ── backlog-pbi-crud.sh ─────────────────────────────────────────────────────

@test "pbi create: título normal da la misma salida que la plantilla" {
  run pbi_create --title "Login con SSO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Created: PBI-001 — Login con SSO"* ]]
  local tpl today expected
  tpl="$(cat "$B/.claude/templates/backlog/pbi-template.md")"
  today="$(date +%Y-%m-%d)"
  expected="${tpl//\{ID\}/001}"
  expected="${expected//\{TITLE\}/Login con SSO}"
  expected="${expected//\{DATE\}/$today}"
  expected="${expected//\{DESCRIPTION\}/TBD}"
  [ "$(cat "$PBIDIR/PBI-001-login-con-sso.md")" = "$expected" ]
  grep -qx 'id_counter: 1' "$B/projects/p/backlog/_config.yaml"
}

@test "pbi create: título con / & \\1 | queda literal" {
  run pbi_create --title 'a/b & c \1 d|e'
  [ "$status" -eq 0 ]
  grep -qxF 'title: "a/b & c \1 d|e"' "$(pbi_file)"
}

@test "pbi create: título con /w no escribe ficheros (sed w)" {
  mkdir -p "$D/pwn-"
  run pbi_create --title "PW/w $D/pwn-"
  [ ! -e "$D/pwn-/g" ]
  grep -qxF "title: \"PW/w $D/pwn-\"" "$(pbi_file)"
}

@test "pbi create: título con /e no ejecuta y queda literal" {
  run pbi_create --title 'X/e'
  [ "$status" -eq 0 ]
  grep -qxF 'title: "X/e"' "$(pbi_file)"
}

@test "pbi create: título con salto de línea se rechaza sin crear nada" {
  run pbi_create --title $'ok\nstate: Done'
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$PBIDIR")" ]
  grep -qx 'id_counter: 0' "$B/projects/p/backlog/_config.yaml"
}

@test "pbi create: tipo y prioridad con / & quedan literales" {
  run pbi_create --title "T" --type 'Bug/Fix & co' --priority '1/High\1'
  [ "$status" -eq 0 ]
  grep -qxF 'type: Bug/Fix & co' "$(pbi_file)"
  grep -qxF 'priority: 1/High\1' "$(pbi_file)"
}

@test "pbi update: valor con / & \\1 | /e queda literal" {
  pbi_create --title "Base" >/dev/null
  run bash "$PBI" update --project p --id 001 --field state --value 'Do/ne & \1 |x/e'
  [ "$status" -eq 0 ]
  grep -qxF 'state: Do/ne & \1 |x/e' "$(pbi_file)"
  grep -qx "updated: $(date +%Y-%m-%d)" "$(pbi_file)"
}

@test "pbi update: valor con salto de línea se rechaza y no toca el fichero" {
  pbi_create --title "Base" >/dev/null
  local before; before="$(cat "$(pbi_file)")"
  run bash "$PBI" update --project p --id 001 --field state --value $'Done\npriority: 1'
  [ "$status" -ne 0 ]
  [ "$(cat "$(pbi_file)")" = "$before" ]
}

@test "pbi update: campo fuera de la expresión cerrada se rechaza" {
  pbi_create --title "Base" >/dev/null
  local before; before="$(cat "$(pbi_file)")"
  run bash "$PBI" update --project p --id 001 --field 'stat.' --value Done
  [ "$status" -ne 0 ]
  [ "$(cat "$(pbi_file)")" = "$before" ]
}

# ── twin-anonymize.sh ───────────────────────────────────────────────────────

twin_setup() {  # twin_setup <root> <slug> <contenido>
  mkdir -p "$1/projects/$2" "$1/.claude/rules"
  printf '%s\n' "$3" > "$1/projects/$2/twin.md"
}

@test "twin: proyectos a.b y x|y se anonimizan literalmente sin tocar axb" {
  local R="$D/root"
  twin_setup "$R" alpha 'uses a.b, A.B, axb, x|y, x and y'
  printf 'a.b\nx|y\n' > "$R/.claude/rules/twin-anon-projects.local.txt"
  TWIN_ROOT_DIR="$R" run bash "$REPO_ROOT/scripts/twin-anonymize.sh" alpha --out "$D/out.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$D/out.md")" = 'uses [PROJECT], [PROJECT], axb, [PROJECT], x and y' ]
}

@test "twin: ROOT_DIR con | y . se quita literal y no toca rutas parecidas" {
  local R="$D/r|t.x"
  twin_setup "$R" alpha "a: \"$R/docs/a.md\"
b: \"$D/r|tXx/docs/b.md\""
  TWIN_ROOT_DIR="$R" run bash "$REPO_ROOT/scripts/twin-anonymize.sh" alpha --out "$D/out.md"
  [ "$status" -eq 0 ]
  grep -qxF 'a: "docs/a.md"' "$D/out.md"
  grep -qxF "b: \"$D/r|tXx/docs/b.md\"" "$D/out.md"
}

@test "twin: slug con . se sustituye literal en twin_id y en la ruta" {
  local R="$D/root"
  twin_setup "$R" p.q 'twin_id: "p.q"
other: "pXq"
ev: projects/p.q/x.md
ev2: projects/pXq/x.md'
  TWIN_ROOT_DIR="$R" run bash "$REPO_ROOT/scripts/twin-anonymize.sh" p.q --out "$D/out.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$D/out.md")" = 'twin_id: "p.q-anon"
other: "pXq"
ev: case-study/x.md
ev2: projects/pXq/x.md' ]
}

@test "twin: entrada normal da la misma salida que antes" {
  local R="$D/root"
  twin_setup "$R" proyecto-alpha "twin_id: \"proyecto-alpha\"
path: \"$R/projects/proyecto-alpha/specs/a.md\"
owner: @ana
name: Acme Corp"
  printf '# comentario\nacme\n' > "$R/.claude/rules/twin-anon-projects.local.txt"
  TWIN_ROOT_DIR="$R" run bash "$REPO_ROOT/scripts/twin-anonymize.sh" proyecto-alpha --out "$D/out.md"
  [ "$status" -eq 0 ]
  [ "$(cat "$D/out.md")" = 'twin_id: "pryct-lp-anon"
path: "case-study/specs/a.md"
owner: @role
name: [PROJECT] Corp' ]
}

# ── loop-budget-check.sh ────────────────────────────────────────────────────

budget() {  # budget <cap> <used>
  mkdir -p "$D/lb/s"
  printf 'skill: s\ndaily_token_cap: %s\nlast_reset: "%s"\ntokens_used_today: %s\n' \
    "$1" "$(date +%Y-%m-%d)" "$2" > "$D/lb/s/loop-budget.md"
}

@test "budget: total de tokens no entero falla cerrado y no ejecuta nada" {
  # SKILL está definida en el guion: su subíndice se expande y ejecuta en main
  budget 1000 "SKILL[\$(touch $D/pwn)]"
  local before; before="$(cat "$D/lb/s/loop-budget.md")"
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s
  [ "$status" -eq 1 ]
  [ ! -e "$D/pwn" ]
  [ "$(cat "$D/lb/s/loop-budget.md")" = "$before" ]
}

@test "budget: total de tokens 1+1 falla cerrado" {
  budget 1000 "1+1"
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s
  [ "$status" -eq 1 ]
}

@test "budget: tope diario no entero falla cerrado" {
  budget "5/0" 10
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s
  [ "$status" -eq 1 ]
}

@test "budget: --update-tokens no entero es error de uso y no escribe" {
  budget 1000 10
  local before; before="$(cat "$D/lb/s/loop-budget.md")"
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s --update-tokens '5/e'
  [ "$status" -eq 2 ]
  [ "$(cat "$D/lb/s/loop-budget.md")" = "$before" ]
}

@test "budget: --update-tokens normal suma y conserva el resto del fichero" {
  budget 1000 10
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s --update-tokens 5
  [ "$status" -eq 0 ]
  [ "$(cat "$D/lb/s/loop-budget.md")" = "skill: s
daily_token_cap: 1000
last_reset: \"$(date +%Y-%m-%d)\"
tokens_used_today: 15" ]
}

@test "budget: día nuevo reinicia el contador literal" {
  mkdir -p "$D/lb/s"
  printf 'daily_token_cap: 1000\nlast_reset: "2020-01-01"\ntokens_used_today: 900\n' > "$D/lb/s/loop-budget.md"
  LOOP_BUDGET_DIR="$D/lb" run bash "$REPO_ROOT/scripts/loop-budget-check.sh" --skill s
  [ "$status" -eq 0 ]
  grep -qx 'tokens_used_today: 0' "$D/lb/s/loop-budget.md"
  grep -qx "last_reset: \"$(date +%Y-%m-%d)\"" "$D/lb/s/loop-budget.md"
}
