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

# ── Auditoría Codex 2026-12-16 (sobre c3af0f5) ────────────────────────────────

@test "AUD13 P1: un fix eliminado a mano (sin git revert) no cuenta como superviviente" {
  fs_repo
  echo "repair" >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair behavior"
  bad="$(git -C "$FSR" rev-parse HEAD)"
  git -C "$FSR" checkout -q HEAD~1 -- f.txt
  git -C "$FSR" commit -q -am "chore: remove repair manually"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_total <<<"$output")" -eq 1 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 0 ]
  [ "$(jq -r .survival_rate <<<"$output")" = "0.0" ]
  [ "$(jq -r '.reverted[0].commit' <<<"$output")" = "${bad:0:7}" ]
  rm -rf "$FSR"
}

@test "AUD13 P1: un fix que sigue presente tras commits posteriores sobrevive" {
  fs_repo
  echo "repair" >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair behavior"
  fs_commit "feat: otra cosa"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 1 ]
  rm -rf "$FSR"
}

@test "AUD13 P2: --branch con ref inexistente falla cerrado (no tasa 1.0)" {
  fs_repo
  fs_commit "fix: uno"
  fs_run --json --days 7 --branch no-such-ref
  [ "$status" -ne 0 ]
  [[ "$output" != *'"survival_rate":1'* ]]
  [[ "$output" == *"no-such-ref"* ]]
  rm -rf "$FSR"
}

@test "AUD13 P2: un fallo de git log se propaga y no da tasa perfecta" {
  fs_repo
  fs_commit "fix: uno"
  shim="$(mktemp -d)"
  cat > "$shim/git" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do [ "$a" = "log" ] && { echo "fatal: simulated log failure" >&2; exit 128; }; done
exec /usr/bin/git "$@"
SH
  chmod +x "$shim/git"
  PATH="$shim:$PATH" fs_run --json --days 7
  [ "$status" -ne 0 ]
  [[ "$output" != *'"survival_rate":1'* ]]
  rm -rf "$FSR" "$shim"
}

# ── Revisión r1 (aud13-fix-survival) ──────────────────────────────────────────

@test "AUD13 r1 P2: ruta con espacio y fix presente sobrevive (sin falso 'eliminado')" {
  fs_repo
  echo "repair" > "$FSR/a b.txt"
  git -C "$FSR" add "a b.txt"
  git -C "$FSR" commit -q -m "fix: repair con espacio"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 1 ]
  rm -rf "$FSR"
}

@test "AUD13 r1 P2: ruta no ASCII y fix presente sobrevive" {
  fs_repo
  echo "repair" > "$FSR/ñandú.txt"
  git -C "$FSR" add .
  git -C "$FSR" commit -q -m "fix: repair no ascii"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 1 ]
  rm -rf "$FSR"
}

@test "AUD13 r1 P2: ruta con espacio y fix reemplazado a mano sigue contando como eliminado" {
  fs_repo
  echo "repair" > "$FSR/a b.txt"
  git -C "$FSR" add "a b.txt"
  git -C "$FSR" commit -q -m "fix: repair con espacio"
  echo "otro" > "$FSR/a b.txt"
  git -C "$FSR" commit -q -am "chore: reemplaza contenido"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 0 ]
  [ "$(jq -r '.reverted[0].reason' <<<"$output")" = "change no longer present" ]
  rm -rf "$FSR"
}

@test "AUD13 r1 P2: lineas triviales (fi) no hacen sobrevivir un fix borrado" {
  fs_repo
  printf 'if x; then\n  echo a\nfi\n' > "$FSR/g.sh"
  git -C "$FSR" add g.sh
  git -C "$FSR" commit -q -m "chore: base script"
  printf 'if y; then\n  guard\nfi\n' >> "$FSR/g.sh"
  git -C "$FSR" commit -q -am "fix: añade guarda"
  git -C "$FSR" checkout -q HEAD~1 -- g.sh
  git -C "$FSR" commit -q -am "chore: quita la guarda a mano"
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 0 ]
  rm -rf "$FSR"
}

@test "AUD13 r1 P2: un fix con lineas significativas presentes sobrevive aunque tenga triviales" {
  fs_repo
  printf 'if y; then\n  guard\nfi\n' >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: añade guarda"
  fs_run --json --days 7
  [ "$(jq -r .fixes_survived <<<"$output")" -eq 1 ]
  rm -rf "$FSR"
}

@test "AUD13 r1 P2: fallo interno de git show falla cerrado (no da fix presente)" {
  fs_repo
  echo repair >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair"
  shim="$(mktemp -d)"
  cat > "$shim/git" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do [ "$a" = "show" ] && { echo "fatal: simulated show failure" >&2; exit 128; }; done
exec /usr/bin/git "$@"
SH
  chmod +x "$shim/git"
  PATH="$shim:$PATH" fs_run --json --days 7
  [ "$status" -eq 2 ]
  [[ "$output" != *'"survival_rate":1'* ]]
  rm -rf "$FSR" "$shim"
}

@test "AUD13 r1 P2: fallo del programa python falla cerrado (no da fix eliminado)" {
  fs_repo
  echo repair >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair"
  shim="$(mktemp -d)"
  cat > "$shim/python3" <<'SH'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in *subprocess*) echo "simulated python crash" >&2; exit 3;; esac; done
exec /usr/bin/python3 "$@"
SH
  chmod +x "$shim/python3"
  PATH="$shim:$PATH" fs_run --json --days 7
  [ "$status" -eq 2 ]
  [[ "$output" != *"change no longer present"* ]]
  rm -rf "$FSR" "$shim"
}

@test "AUD13 r2 H1: excepcion real de python (codigo 1) falla cerrado, no cuenta como fix eliminado" {
  fs_repo
  echo repair >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair"
  shim="$(mktemp -d)"
  cat > "$shim/python3" <<'SH'
#!/usr/bin/env bash
# Ejecuta el programa real; sitecustomize hace que subprocess.run lance una excepcion real.
for a in "$@"; do case "$a" in *subprocess*) PYTHONPATH="$(dirname "$0")${PYTHONPATH:+:$PYTHONPATH}" exec /usr/bin/python3 "$@";; esac; done
exec /usr/bin/python3 "$@"
SH
  chmod +x "$shim/python3"
  cat > "$shim/sitecustomize.py" <<'PY'
import subprocess
def _boom(*a, **k):
    raise RuntimeError("crash")
subprocess.run = _boom
PY
  PATH="$shim:$PATH" fs_run --json --days 7
  [ "$status" -eq 2 ]
  [[ "$output" != *"change no longer present"* ]]
  rm -rf "$FSR" "$shim"
}

@test "AUD13 r2 H2: diff.dstPrefix en la config no da falso eliminado" {
  fs_repo
  echo repair >> "$FSR/f.txt"
  git -C "$FSR" commit -q -am "fix: repair"
  git -C "$FSR" config diff.dstPrefix dst/
  git -C "$FSR" config diff.srcPrefix src/
  fs_run --json --days 7
  [ "$status" -eq 0 ]
  [[ "$output" == *'"fixes_survived": 1'* ]]
  [[ "$output" != *"change no longer present"* ]]
  rm -rf "$FSR"
}
