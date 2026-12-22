#!/usr/bin/env bats
# test-spec188-f4-survival.bats — SPEC-188 F4 tests
# Tests for Fix Survival Check
# Run: bats tests/test-spec188-f4-survival.bats
# Ref: SPEC-188 F4 — docs/propuestas/SPEC-188-root-cause-investigation-architecture.md

bats_require_minimum_version 1.5.0

# El clon de CI no tiene rama local main: los tests sobre el repo real miden HEAD.
setup() {
  REPO_ROOT="$(git -C "$(dirname "$BATS_TEST_FILENAME")" rev-parse --show-toplevel 2>/dev/null || pwd)"
  SURVIVAL_SCRIPT="${REPO_ROOT}/scripts/fix-survival-check.sh"
  export CLAUDE_PROJECT_DIR="$REPO_ROOT"
}

# 1 — fix-survival-check.sh exists and is executable
@test "fix-survival-check.sh exists and is executable" {
  [ -f "$SURVIVAL_SCRIPT" ]
  [ -x "$SURVIVAL_SCRIPT" ]
}

# 2 — --json flag produces valid JSON
@test "fix-survival-check.sh --json produces valid JSON" {
  run bash "$SURVIVAL_SCRIPT" --json --days 7 --branch HEAD
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "import sys, json; json.load(sys.stdin)"
}

# 3 — survival_rate is in [0, 1]
@test "fix-survival-check.sh survival_rate is in [0.0, 1.0]" {
  OUTPUT=$(bash "$SURVIVAL_SCRIPT" --json --days 7 --branch HEAD)
  python3 -c "
import sys, json
d = json.loads('''$OUTPUT''')
rate = d.get('survival_rate', -1)
assert 0.0 <= float(rate) <= 1.0, f'survival_rate {rate} not in [0,1]'
print('ok:', rate)
"
}

# 4 — JSON output contains all required fields
@test "fix-survival-check.sh JSON has required fields" {
  OUTPUT=$(bash "$SURVIVAL_SCRIPT" --json --days 7 --branch HEAD)
  python3 -c "
import sys, json
d = json.loads('''$OUTPUT''')
required = ['week', 'checked_at', 'days_back', 'fixes_total', 'fixes_survived', 'survival_rate', 'reverted']
missing = [k for k in required if k not in d]
if missing:
    print('Missing fields:', missing, file=sys.stderr)
    sys.exit(1)
print('all fields present')
"
}

# 5 — reverted field is a list
@test "fix-survival-check.sh reverted field is a JSON array" {
  OUTPUT=$(bash "$SURVIVAL_SCRIPT" --json --days 7 --branch HEAD)
  python3 -c "
import sys, json
d = json.loads('''$OUTPUT''')
assert isinstance(d.get('reverted'), list), 'reverted is not a list'
print('reverted is list, len:', len(d['reverted']))
"
}

# 9 — fix-survival-check.sh handles zero commits gracefully
@test "fix-survival-check.sh handles zero fix commits (--days 0)" {
  run bash "$SURVIVAL_SCRIPT" --json --days 0 --branch HEAD
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "
import sys, json
d = json.load(sys.stdin)
assert d['fixes_total'] >= 0
print('fixes_total:', d['fixes_total'])
"
}

# ── Comportamiento con repositorio git sintético (SE-456) ─────────────────────

fs_repo() {
  FSR="$(mktemp -d)"
  git -C "$FSR" init -q -b main
  git -C "$FSR" config user.email t@example.org
  git -C "$FSR" config user.name t
  git -C "$FSR" config commit.gpgsign false
  echo base > "$FSR/f.txt"
  git -C "$FSR" add f.txt
  git -C "$FSR" commit -q -m "chore: base"
}

fs_commit() {  # fs_commit "<asunto>"
  echo "$RANDOM$RANDOM" >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "$1"
}

fs_run() { CLAUDE_PROJECT_DIR="$FSR" run bash "$SURVIVAL_SCRIPT" "$@"; }

@test "SPEC-188 F4: solo cuentan commits fix(, fix:, hotfix y bugfix; el resto no" {
  fs_repo
  fs_commit "fix: uno"
  fs_commit "fix(core): dos"
  fs_commit "hotfix: tres"
  fs_commit "bugfix(x): cuatro"
  fs_commit "feat: nueva cosa"
  fs_commit "chore: fix de estilo en medio"
  fs_commit "docs: prefix fixed"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_total <<<"$output")" -eq 4 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 4 ]
  [ "$(jq -r .survival_rate <<<"$output")" = "1.0" ]
  [ "$(jq -c .reverted <<<"$output")" = "[]" ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: un fix revertido con git revert no sobrevive y se lista con su SHA corto" {
  fs_repo
  fs_commit "fix: bueno"
  fs_commit "fix: malo"
  bad="$(git -C "$FSR" rev-parse HEAD)"
  git -C "$FSR" revert --no-edit HEAD >/dev/null
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_total <<<"$output")" -eq 2 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 1 ]
  [ "$(jq -r .survival_rate <<<"$output")" = "0.5" ]
  [ "$(jq -r '.reverted|length' <<<"$output")" -eq 1 ]
  [ "$(jq -r '.reverted[0].commit' <<<"$output")" = "${bad:0:7}" ]
  [ "$(jq -r '.reverted[0].subject' <<<"$output")" = "fix: malo" ]
  [ "$(jq -r '.reverted[0].reason' <<<"$output")" = "revert detected" ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: la tasa de supervivencia se redondea a 4 decimales (2 de 3)" {
  fs_repo
  fs_commit "fix: a"
  fs_commit "fix: b"
  fs_commit "fix: c"
  git -C "$FSR" revert --no-edit HEAD >/dev/null
  fs_run --json --days 7
  [ "$(jq -r .survival_rate <<<"$output")" = "0.6667" ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 2 ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: asunto del fix con comillas no rompe el JSON del revertido" {
  fs_repo
  fs_commit 'fix: arregla "el" caso'
  git -C "$FSR" revert --no-edit HEAD >/dev/null
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r '.reverted[0].subject' <<<"$output")" = 'fix: arregla "el" caso' ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: sin commits fix la tasa es 1.0 y el total 0" {
  fs_repo
  fs_commit "feat: algo"
  fs_run --json --days 7
  [ "$(jq -r .fixes_total <<<"$output")" -eq 0 ]
  [ "$(jq -r .survival_rate <<<"$output")" = "1.0" ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: --branch limita la búsqueda a esa rama" {
  fs_repo
  git -C "$FSR" checkout -q -b otra
  fs_commit "fix: solo en otra"
  git -C "$FSR" checkout -q main
  fs_run --json --days 7 --branch main
  [ "$(jq -r .fixes_total <<<"$output")" -eq 0 ]
  fs_run --json --days 7 --branch otra
  [ "$(jq -r .fixes_total <<<"$output")" -eq 1 ]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: salida de texto con resumen, periodo y lista de revertidos" {
  fs_repo
  fs_commit "fix: bueno"
  fs_commit "fix: malo"
  git -C "$FSR" revert --no-edit HEAD >/dev/null
  fs_run --days 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"Fix Survival Report"* ]]
  [[ "$output" == *"last 3 days"* ]]
  [[ "$output" == *"Fixes:    1/2 survived"* ]]
  [[ "$output" == *"Rate:     0.5"* ]]
  [[ "$output" == *"Reverted:"* ]]
  [[ "$output" == *"fix: malo"* ]]
}

@test "SPEC-188 F4: salida de texto sin revertidos no imprime la sección Reverted" {
  fs_repo
  fs_commit "fix: bueno"
  fs_run
  [[ "$output" == *"Fixes:    1/1 survived"* ]]
  [[ "$output" != *"Reverted:"* ]]
  rm -rf "$FSR"
}

@test "SPEC-188 F4: fuera de un repositorio git sale con 1 y error JSON" {
  d="$(mktemp -d)"
  CLAUDE_PROJECT_DIR="$d" run bash "$SURVIVAL_SCRIPT" --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a git repository"* ]]
  rm -rf "$d"
}

@test "SPEC-188 F4: days_back y la semana ISO salen en el JSON" {
  fs_repo
  fs_run --json --days 14
  [ "$(jq -r .days_back <<<"$output")" -eq 14 ]
  [[ "$(jq -r .week <<<"$output")" =~ ^[0-9]{4}-W[0-9]{2}$ ]]
  [[ "$(jq -r .checked_at <<<"$output")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$ ]]
  rm -rf "$FSR"
}

# ── Fallo cerrado ante ref inexistente o error de git log (auditoría Codex, P2) ──

# Repo sintético en disco (no en /tmp, que es tmpfs); se borra con find -delete.
fs_repo_cache() {
  local base="${SURVIVAL_TMP_BASE:-$HOME/.cache/savia-test-tmp/survival}"
  mkdir -p "$base" 2>/dev/null || base="$BATS_TEST_TMPDIR"
  FSR="$(mktemp -d -p "$base")"
  git -C "$FSR" init -q -b main
  git -C "$FSR" config user.email t@example.org
  git -C "$FSR" config user.name t
  git -C "$FSR" config commit.gpgsign false
  echo base > "$FSR/f.txt"
  git -C "$FSR" add f.txt
  git -C "$FSR" commit -q -m "chore: base"
}

fs_cleanup() { find "$FSR" -delete; }

@test "SPEC-188 F4: una ref inexistente sale con código distinto de 0, error en stderr y sin tasa 1.0" {
  fs_repo_cache
  fs_commit "fix: uno"
  CLAUDE_PROJECT_DIR="$FSR" run --separate-stderr bash "$SURVIVAL_SCRIPT" --json --days 7 --branch no-such-ref
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no-such-ref"* ]]
  [[ "$output" != *"survival_rate"* ]]
  fs_cleanup
}

@test "SPEC-188 F4: un error de git log no se convierte en cero fixes y tasa 1.0" {
  fs_repo_cache
  fs_commit "fix: uno"
  # Objeto corrupto: la ref resuelve pero git log falla al leer el historial.
  obj="$(git -C "$FSR" rev-parse HEAD)"
  chmod u+w "$FSR/.git/objects/${obj:0:2}/${obj:2}"
  printf 'basura' > "$FSR/.git/objects/${obj:0:2}/${obj:2}"
  CLAUDE_PROJECT_DIR="$FSR" run --separate-stderr bash "$SURVIVAL_SCRIPT" --json --days 7
  [ "$status" -ne 0 ]
  [[ "$output" != *"survival_rate"* ]]
  [ -n "$stderr" ]
  fs_cleanup
}

# ── Sin rutas personales en el test público (revisión r1, P1-1) ──

@test "SPEC-188 F4: fs_repo_cache no fija ninguna ruta personal en el fichero" {
  # Patrón genérico: cualquier /home/<usuario> o /Users/<usuario> literal, sin nombrar a nadie.
  run grep -nE '/(home|Users)/[A-Za-z0-9._-]+' "$BATS_TEST_FILENAME"
  [ "$status" -eq 1 ]
}

@test "SPEC-188 F4: fs_repo_cache sin SURVIVAL_TMP_BASE usa HOME, no una ruta fija" {
  unset SURVIVAL_TMP_BASE
  export HOME="$BATS_TEST_TMPDIR/otro-home"
  mkdir -p "$HOME"
  fs_repo_cache
  [[ "$FSR" == "$BATS_TEST_TMPDIR"/* ]]
  fs_cleanup
}
