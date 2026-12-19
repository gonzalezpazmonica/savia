#!/usr/bin/env bats
# test-ci-duration-report.bats — ci-duration.sh sobre la API de jobs de Actions.
# Regresión: `gh run list --json jobs` no existe ("Unknown JSON field"); el guion
# lo tragaba con 2>/dev/null y medía siempre el caché vacío. Ahora los datos
# vienen de `gh api actions/runs/<id>/jobs`; aquí se prueba con una fixture, sin red.
# Ref: SE-361

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  WRAP="$REPO_ROOT/scripts/ci-duration.sh"
  FIX="$REPO_ROOT/tests/fixtures/ci-duration-runs.json"
  TMPD="$(mktemp -d)"
  export REPO_ROOT WRAP FIX TMPD
}

teardown() {
  [[ -d "${TMPD:-}" ]] && rm -rf "$TMPD"
}

jq_py() { python3 -c "import sys,json; d=json.load(sys.stdin); $1"; }

@test "el guion ya no usa el campo inexistente 'jobs' de gh run list" {
  run grep -n -- "--json jobs" "$WRAP"
  [[ "$status" -ne 0 ]]
}

@test "fixture: mediana de CI verde = 20,275 min y camino crítico = BATS Hook Tests" {
  run bash "$WRAP" --offline --runs "$FIX" --format json --last 30
  [[ "$status" -eq 0 ]]
  echo "$output" | jq_py "
s = d['summary']
assert s['green_runs'] == 4, s
assert s['prs'] == 3, s
assert abs(s['median_green_min'] - 20.275) < 0.01, s
assert s['critical_path']['job'] == 'BATS Hook Tests', s
assert s['critical_path']['median_s'] == 1205, s
"
}

@test "fixture: reparto preparación/ejecución del job BATS" {
  run bash "$WRAP" --offline --runs "$FIX" --format json
  [[ "$status" -eq 0 ]]
  echo "$output" | jq_py "
sp = d['bats_split']
assert sp['total_s'] == 1205, sp
assert 0 < sp['prep_s'] < 120, sp
assert sp['fixed_s'] > 0.6 * sp['total_s'], sp
# medianas por parte: la suma no es exacta (mediana no es aditiva), tolerancia 1 %
assert abs(sp['prep_s'] + sp['select_s'] + sp['quality_s'] + sp['fixed_s'] - sp['steps_sum_s']) < 0.01 * sp['total_s'], sp
"
}

@test "fixture: duración por run, por job y por paso" {
  run bash "$WRAP" --offline --runs "$FIX" --format json
  [[ "$status" -eq 0 ]]
  echo "$output" | jq_py "
assert len(d['runs']) == 5, len(d['runs'])
r = [x for x in d['runs'] if x['id'] == 47049488496][0]
assert r['total_s'] == 1279, r
assert r['critical_job'] == 'BATS Hook Tests', r
assert r['jobs']['BATS Hook Tests'] == 1276, r
assert d['jobs']['BATS Hook Tests']['median_s'] == 1205
assert any(s['median_s'] > 100 for s in d['steps'].values())
"
}

@test "fixture: los runs rojos no entran en la mediana pero se cuentan" {
  run bash "$WRAP" --offline --runs "$FIX" --format json
  [[ "$status" -eq 0 ]]
  echo "$output" | jq_py "
assert d['summary']['red_runs'] == 1, d['summary']
"
}

@test "--last N recorta a las N PR fusionadas más recientes" {
  run bash "$WRAP" --offline --runs "$FIX" --format json --last 1
  [[ "$status" -eq 0 ]]
  echo "$output" | jq_py "
assert d['summary']['prs'] == 1, d['summary']
assert d['summary']['green_runs'] == 1, d['summary']
assert d['summary']['median_green_min'] == 21.316666666666666 or abs(d['summary']['median_green_min'] - 21.32) < 0.01
"
}

@test "salida markdown da mediana y camino crítico" {
  run bash "$WRAP" --offline --runs "$FIX" --format markdown
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"Mediana de CI verde"* ]]
  [[ "$output" == *"Camino crítico"* ]]
  [[ "$output" == *"BATS Hook Tests"* ]]
}

@test "no escribe dentro del repo (sin data/ ni output/ nuevos)" {
  before="$(git -C "$REPO_ROOT" status --porcelain | wc -l)"
  run bash "$WRAP" --offline --runs "$FIX" --format markdown
  [[ "$status" -eq 0 ]]
  after="$(git -C "$REPO_ROOT" status --porcelain | wc -l)"
  [[ "$before" -eq "$after" ]]
}

@test "--runs inexistente falla con mensaje, no en silencio" {
  run bash "$WRAP" --offline --runs "$TMPD/no-existe.json" --format json
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"no existe"* ]]
}

@test "gh falla al recoger → error explícito, no caché vacío en silencio" {
  mkdir -p "$TMPD/bin"
  printf '#!/usr/bin/env bash\necho "boom" >&2\nexit 1\n' > "$TMPD/bin/gh"
  chmod +x "$TMPD/bin/gh"
  PATH="$TMPD/bin:$PATH" run bash "$WRAP" --last 3 --format json
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"gh"* ]]
}
