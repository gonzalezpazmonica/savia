#!/usr/bin/env bats
# test-bus-factor-analysis.bats — calibracion SE-376 de la skill bus-factor-analysis
# Ref: docs/rules/domain/bus-factor-protocol.md
# Ref: .claude/skills/bus-factor-analysis/DOMAIN.md (algoritmo CST + set cover 50%)
# Repos git sinteticos con autores y commits controlados: el bus factor
# esperado se conoce de antemano.

SCRIPT="scripts/bus-factor-scan.py"
SCAN_SH="scripts/bus-factor-scan.sh"
REPORT_SH="scripts/bus-factor-report.sh"
DIST_SH="scripts/bus-factor-distribute.sh"

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  PY="$REPO_ROOT/$SCRIPT"
  TMPDIR_TEST="$(mktemp -d)"
  export BF_OUTPUT_DIR="$TMPDIR_TEST/out"
  export CLAUDE_PROJECT_DIR="$TMPDIR_TEST/ws"
  mkdir -p "$BF_OUTPUT_DIR" "$CLAUDE_PROJECT_DIR"
}

teardown() {
  [ -n "${TMPDIR_TEST:-}" ] && rm -rf "$TMPDIR_TEST"
}

# mkrepo <dir>: repo vacio con rama main
mkrepo() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
}

# commit_as <repo> <nombre> <email> <fichero> <lineas>
commit_as() {
  local repo="$1" name="$2" email="$3" file="$4" n="$5" i
  mkdir -p "$(dirname "$repo/$file")"
  for ((i = 1; i <= n; i++)); do echo "$name linea $i $RANDOM" >> "$repo/$file"; done
  git -C "$repo" add -A
  git -C "$repo" -c user.name="$name" -c user.email="$email" -c commit.gpgsign=false \
    commit -q --no-verify -m "cambio $file"
}

# scan <repo>: ejecuta el motor y deja el JSON en $TMPDIR_TEST/scan.json
scan() {
  python3 "$PY" "$@" > "$TMPDIR_TEST/scan.json"
}

# jq_py <expr>: evalua una expresion python sobre el JSON (variable d)
jq_py() {
  python3 -c "import json; d=json.load(open('$TMPDIR_TEST/scan.json')); print($1)"
}

# ── Contrato basico ──────────────────────────────────────────────────────────

@test "target scripts tienen set -uo pipefail" {
  grep -q "set -uo pipefail" "$REPO_ROOT/$SCAN_SH"
  grep -q "set -uo pipefail" "$REPO_ROOT/$REPORT_SH"
  grep -q "set -uo pipefail" "$REPO_ROOT/$DIST_SH"
}

@test "un solo autor: modulo BF=1 CRITICAL con owner unico" {
  local r="$TMPDIR_TEST/solo"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  commit_as "$r" Ana ana@corp.example src/m/b.py 10
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "CRITICAL" ]
  [ "$(jq_py "[o['dev'] for o in d['modules'][0]['owners']]")" = "['ana@corp.example']" ]
}

@test "definicion documentada: 4 ficheros con 4 owners distintos dan BF=2 (cubrir 50%)" {
  local r="$TMPDIR_TEST/cuatro"; mkrepo "$r"
  for p in a b c d; do commit_as "$r" "Dev$p" "$p@corp.example" "src/m/$p.py" 10; done
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "2" ]
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "HIGH" ]
}

@test "boundary large: 8 ficheros con 8 owners dan BF=4 y riesgo LOW" {
  local r="$TMPDIR_TEST/ocho"; mkrepo "$r"
  for p in a b c d e f g h; do commit_as "$r" "Dev$p" "$p@corp.example" "src/m/$p.py" 3; done
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "4" ]
  [ "$(jq_py "d['summary']['low']")" = "1" ]
}

# ── Identidad de autores ────────────────────────────────────────────────────

@test "mailmap: dos emails de la misma persona cuentan como un solo autor" {
  local r="$TMPDIR_TEST/mailmap"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  commit_as "$r" Ana ana.casa@home.example src/m/a.py 10
  commit_as "$r" Bob bob@corp.example src/m/a.py 15
  printf 'Ana <ana@corp.example> <ana.casa@home.example>\n' > "$r/.mailmap"
  git -C "$r" add .mailmap
  git -C "$r" -c user.name=Ana -c user.email=ana@corp.example -c commit.gpgsign=false \
    commit -q --no-verify -m mailmap
  scan "$r"
  # Ana suma 20 de 35 cambios (0.57): owner claro; sin mailmap ganaba Bob con 0.43
  [ "$(jq_py "[o['dev'] for m in d['modules'] if m['name']=='src/m' for f in m['files'] for o in f['owners']]")" = "['ana@corp.example']" ]
  [ "$(jq_py "[w for m in d['modules'] if m['name']=='src/m' for f in m['files'] for w in f['warnings']]")" = "[]" ]
}

@test "falso positivo de bot rechazado: email humano terminado en ci@ se cuenta" {
  local r="$TMPDIR_TEST/marci"; mkrepo "$r"
  commit_as "$r" Marci marci@corp.example src/m/a.py 10
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
  [ "$(jq_py "d['modules'][0]['owners'][0]['dev']")" = "marci@corp.example" ]
}

@test "humano con email noreply de GitHub se cuenta y el bot dependabot se excluye" {
  local r="$TMPDIR_TEST/noreply"; mkrepo "$r"
  commit_as "$r" Gh "12345+gh@users.noreply.github.com" src/m/a.py 10
  commit_as "$r" "dependabot[bot]" "49699333+dependabot[bot]@users.noreply.github.com" src/m/a.py 50
  scan "$r"
  [ "$(jq_py "[o['dev'] for o in d['modules'][0]['files'][0]['owners']]")" = "['12345+gh@users.noreply.github.com']" ]
  [ "$(jq_py "d['modules'][0]['files'][0]['owners'][0]['score']")" = "1.0" ]
}

@test "bots de CI con prefijo (gitlab-ci@, jenkins-ci@, build-noreply@, release-no-reply@) se excluyen" {
  local r="$TMPDIR_TEST/cibots"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  commit_as "$r" "GitLab CI" gitlab-ci@corp.example src/m/a.py 40
  commit_as "$r" Jenkins jenkins-ci@corp.example src/m/a.py 40
  commit_as "$r" Build build-noreply@corp.example src/m/a.py 40
  commit_as "$r" Release release-no-reply@corp.example src/m/a.py 40
  scan "$r"
  [ "$(jq_py "[(o['dev'], o['score']) for o in d['modules'][0]['files'][0]['owners']]")" = "[('ana@corp.example', 1.0)]" ]
}

@test "frontera humano/bot: ci@ o noreply dentro de una palabra no es bot (luci@, marcinoreply@)" {
  local r="$TMPDIR_TEST/cihumanos"; mkrepo "$r"
  commit_as "$r" Luci luci@corp.example src/m/a.py 10
  commit_as "$r" Marci marcinoreply@corp.example src/m/b.py 10
  scan "$r"
  [ "$(jq_py "sorted(o['dev'] for f in d['modules'][0]['files'] for o in f['owners'])")" = "['luci@corp.example', 'marcinoreply@corp.example']" ]
}

@test "merge: el autor del commit de merge no se convierte en owner" {
  local r="$TMPDIR_TEST/merge" wt="$TMPDIR_TEST/merge-wt"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  git -C "$r" worktree add -q -b feat "$wt"
  commit_as "$wt" Bob bob@corp.example src/m/b.py 20
  commit_as "$r" Ana ana@corp.example src/m/c.py 5
  git -C "$r" -c user.name=Merger -c user.email=merger@corp.example -c commit.gpgsign=false \
    merge -q --no-ff --no-verify feat -m merge
  scan "$r"
  [ "$(jq_py "sorted({o['dev'] for f in d['modules'][0]['files'] for o in f['owners']})")" = "['ana@corp.example', 'bob@corp.example']" ]
}

# ── Rutas ───────────────────────────────────────────────────────────────────

@test "fichero renombrado conserva el historial del autor original" {
  local r="$TMPDIR_TEST/rename"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/viejo.py 30
  git -C "$r" mv src/m/viejo.py src/m/nuevo.py
  commit_as "$r" Bob bob@corp.example src/m/nuevo.py 5
  scan "$r"
  [ "$(jq_py "d['modules'][0]['files'][0]['owners'][0]['dev']")" = "ana@corp.example" ]
}

@test "rutas con espacios se agrupan y tienen historial" {
  local r="$TMPDIR_TEST/espacios"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example "src/mi modulo/a b.py" 10
  scan "$r"
  [ "$(jq_py "d['modules'][0]['name']")" = "src/mi modulo" ]
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
}

@test "rutas no ASCII no se rompen por el quoting de git (invalid module name)" {
  local r="$TMPDIR_TEST/unicode"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example "src/m/ñandú.py" 10
  scan "$r"
  [ "$(jq_py "d['modules'][0]['name']")" = "src/m" ]
  [ "$(jq_py "d['modules'][0]['files'][0]['path']")" = "src/m/ñandú.py" ]
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
}

@test "escanear un subdirectorio de un repo encuentra el historial" {
  local r="$TMPDIR_TEST/subdir"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example app/src/m/a.py 10
  scan "$r/app"
  [ "$(jq_py "d['modules'][0]['name']")" = "src/m" ]
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
}

# ── Repos vacios y errores ──────────────────────────────────────────────────

@test "empty: repo sin commits devuelve JSON valido, exit 0 y no_tracked_files" {
  local r="$TMPDIR_TEST/vacio"; mkrepo "$r"
  run python3 "$PY" "$r"
  [ "$status" -eq 0 ]
  echo "$output" > "$TMPDIR_TEST/scan.json"
  [ "$(jq_py "d['warnings']")" = "['no_tracked_files']" ]
  [ "$(jq_py "d['summary']['total_modules']")" = "0" ]
}

@test "zero history: ficheros sin commits no se clasifican CRITICAL sino UNKNOWN" {
  local r="$TMPDIR_TEST/staged"; mkrepo "$r"
  mkdir -p "$r/src/m"; echo x > "$r/src/m/a.py"; git -C "$r" add -A
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "0" ]
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "UNKNOWN" ]
  [ "$(jq_py "d['summary']['critical']")" = "0" ]
  [ "$(jq_py "d['summary']['unknown']")" = "1" ]
}

@test "error: directorio que no es repo git falla con exit 1" {
  mkdir -p "$TMPDIR_TEST/plain"
  run python3 "$PY" "$TMPDIR_TEST/plain"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no es un repositorio git"* ]]
}

@test "error: directorio inexistente falla con exit 1" {
  run python3 "$PY" "$TMPDIR_TEST/no-existe"
  [ "$status" -eq 1 ]
}

@test "sin DeprecationWarning en stderr y generated_at en UTC con sufijo Z" {
  local r="$TMPDIR_TEST/ts"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 3
  run python3 -W error::DeprecationWarning "$PY" "$r"
  [ "$status" -eq 0 ]
  echo "$output" > "$TMPDIR_TEST/scan.json"
  [[ "$(jq_py "d['generated_at']")" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T.*Z$ ]]
}

# ── Wrapper scan.sh ─────────────────────────────────────────────────────────

@test "scan.sh rechaza --format distinto de json (invalid)" {
  local r="$TMPDIR_TEST/fmt"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example a.py 1
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r" --format xml
  [ "$status" -eq 1 ]
}

@test "scan.sh propaga el fallo del motor y no anuncia un output inexistente" {
  local r="$TMPDIR_TEST/fail"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example a.py 1
  touch "$TMPDIR_TEST/soy-fichero"
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r" --output "$TMPDIR_TEST/soy-fichero/x.json"
  [ "$status" -ne 0 ]
  [[ "$output" != *"output escrito"* ]]
}

# ── report.sh y distribute.sh ───────────────────────────────────────────────

@test "report rechaza usar el scan de otro proyecto (no fallback cruzado)" {
  echo '{"project":"otro","modules":[],"summary":{}}' > "$BF_OUTPUT_DIR/otro-20261003T000000Z.json"
  run bash "$REPO_ROOT/$REPORT_SH" --project "$TMPDIR_TEST/foo" --format json
  [ "$status" -eq 1 ]
  [[ "$output" != *'"otro"'* ]]
}

@test "report no confunde app con app-backend (prefijo comun)" {
  echo '{"project":"app","modules":[],"summary":{}}' > "$BF_OUTPUT_DIR/app-20261001T000000Z.json"
  echo '{"project":"app-backend","modules":[],"summary":{}}' > "$BF_OUTPUT_DIR/app-backend-20261003T000000Z.json"
  touch -d '2026-10-01' "$BF_OUTPUT_DIR/app-20261001T000000Z.json"
  run bash "$REPO_ROOT/$REPORT_SH" --project "$TMPDIR_TEST/app" --format json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"project": "app"'* ]]
}

@test "report falla con exit != 0 ante JSON invalido" {
  echo 'no es json' > "$BF_OUTPUT_DIR/roto-20261003T000000Z.json"
  run bash "$REPO_ROOT/$REPORT_SH" --project "$TMPDIR_TEST/roto"
  [ "$status" -ne 0 ]
}

@test "report rechaza un --format desconocido" {
  echo '{"project":"ok","modules":[],"summary":{}}' > "$BF_OUTPUT_DIR/ok-20261003T000000Z.json"
  run bash "$REPO_ROOT/$REPORT_SH" --project "$TMPDIR_TEST/ok" --format pdf
  [ "$status" -eq 1 ]
}

@test "distribute falla con exit != 0 ante JSON invalido" {
  echo '{roto' > "$BF_OUTPUT_DIR/roto-20261003T000000Z.json"
  run bash "$REPO_ROOT/$DIST_SH" --project "$TMPDIR_TEST/roto" --target ana@corp.example
  [ "$status" -ne 0 ]
}

@test "pipeline real: scan.sh + report.sh muestran UNKNOWN y CRITICAL por separado" {
  local r="$TMPDIR_TEST/pipe"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  mkdir -p "$r/lib/x"; echo y > "$r/lib/x/b.py"; git -C "$r" add -A
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r"
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/$REPORT_SH" --project "$r" --format json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"unknown": 1'* ]]
  [[ "$output" == *'"critical": 1'* ]]
}

# ── SE-376 S03 g8: huecos que dejaban vivos mutantes del motor ───────────────

# files_of <modulo>: rutas de los ficheros de un modulo, en el orden del JSON
files_of() { jq_py "[f['path'] for m in d['modules'] if m['name']=='$1' for f in m['files']]"; }

@test "g8: bots sin [bot] ni noreply se excluyen por nombre, sin distinguir mayusculas" {
  local spec name email i=0
  for spec in "github-actions|gha@corp.example" "Renovate Runner|rr@corp.example" "snyk-bot|sb@corp.example" \
              "Automated Release|rel@corp.example" "DEPENDABOT|d2@corp.example" "Dependabot Preview|d3@corp.example"; do
    name="${spec%%|*}"; email="${spec##*|}"; i=$((i + 1))
    local r="$TMPDIR_TEST/bot$i"; mkrepo "$r"
    commit_as "$r" Ana ana@corp.example src/m/a.py 10
    commit_as "$r" "$name" "$email" src/m/a.py 30
    scan "$r"
    [ "$(jq_py "[o['dev'] for o in d['modules'][0]['files'][0]['owners']]")" = "['ana@corp.example']" ] \
      || { echo "bot '$name' contado como humano"; return 1; }
  done
}

@test "g8: el commit de un bot entre dos humanos no suma a ninguno (empate 50/50 intacto)" {
  local r="$TMPDIR_TEST/entre"; mkrepo "$r"
  commit_as "$r" Bob bob@corp.example src/m/a.py 10
  commit_as "$r" "dependabot[bot]" bot@corp.example src/m/a.py 30
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  scan "$r"
  [ "$(jq_py "d['modules'][0]['files'][0]['bus_factor']")" = "2" ]
  [ "$(jq_py "sorted(o['score'] for o in d['modules'][0]['files'][0]['owners'])")" = "[0.5, 0.5]" ]
  # el modulo se cubre con un solo autor aunque el fichero tenga dos owners
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
}

@test "g8: un fichero con atributo -diff se excluye; BF_EXCLUDE_BINARY=0|false|no lo vuelve a incluir" {
  local r="$TMPDIR_TEST/bin"; mkrepo "$r"
  printf '*.dat -diff\n' > "$r/.gitattributes"
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  commit_as "$r" Bob bob@corp.example src/m/blob.dat 10
  scan "$r"
  [ "$(files_of src/m)" = "['src/m/a.py']" ]
  local v
  for v in 0 false no; do
    BF_EXCLUDE_BINARY=$v scan "$r"
    [ "$(files_of src/m)" = "['src/m/a.py', 'src/m/blob.dat']" ] || { echo "BF_EXCLUDE_BINARY=$v no incluye el fichero"; return 1; }
  done
}

@test "g8: un fichero de texto cuya ruta contiene '-text' o 'unset' no se descarta como binario" {
  local r="$TMPDIR_TEST/nombres"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/my-text.py 10
  commit_as "$r" Ana ana@corp.example src/m/unset.py 10
  commit_as "$r" Ana ana@corp.example src/m/plain.py 10
  scan "$r"
  [ "$(files_of src/m)" = "['src/m/my-text.py', 'src/m/plain.py', 'src/m/unset.py']" ]
}

@test "g8: BF_EXCLUDE_GENERATED_PATTERNS casa por nombre exacto y por ruta con directorio" {
  local r="$TMPDIR_TEST/gen"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/schema.py 5
  commit_as "$r" Ana ana@corp.example src/m/gen/x.go 5
  commit_as "$r" Ana ana@corp.example src/m/keep.py 5
  BF_EXCLUDE_GENERATED_PATTERNS="schema.py,src/m/gen/*.go" scan "$r"
  [ "$(files_of src/m)" = "['src/m/keep.py']" ]
  scan "$r"
  [ "$(files_of src/m)" = "['src/m/gen/x.go', 'src/m/keep.py', 'src/m/schema.py']" ]
}

@test "g8: modulo solo con commits de bots queda UNKNOWN con aviso no_history_in_module" {
  local r="$TMPDIR_TEST/solobot"; mkrepo "$r"
  commit_as "$r" "renovate[bot]" rn@corp.example src/m/a.py 5
  scan "$r"
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "UNKNOWN" ]
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "0" ]
  [ "$(jq_py "d['modules'][0]['warnings']")" = "['no_history_in_module']" ]
  [ "$(jq_py "d['summary']['unknown']")" = "1" ]
}

@test "g8: set cover se detiene cuando ningun autor restante aporta ficheros nuevos" {
  local r="$TMPDIR_TEST/cover"; mkrepo "$r"
  local f
  for f in f1 f2; do
    commit_as "$r" Ana ana@corp.example "src/m/$f.py" 10
    commit_as "$r" Bob bob@corp.example "src/m/$f.py" 10
  done
  for f in f3 f4 f5 f6; do commit_as "$r" "dependabot[bot]" bot@corp.example "src/m/$f.py" 5; done
  scan "$r"
  # Ana cubre 2 de 6 ficheros (objetivo 3); Bob solo repite f1 y f2: no se anade
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "1" ]
  [ "$(jq_py "[o['files_owned'] for o in d['modules'][0]['owners']]")" = "[2]" ]
}

@test "g8: files_owned cuenta los ficheros del autor, no los cubiertos hasta ese momento" {
  local r="$TMPDIR_TEST/owned"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 10
  commit_as "$r" Ana ana@corp.example src/m/b.py 10
  commit_as "$r" Bob bob@corp.example src/m/c.py 10
  commit_as "$r" Cleo cleo@corp.example src/m/d.py 10
  commit_as "$r" Dan dan@corp.example src/m/e.py 10
  commit_as "$r" Eva eva@corp.example src/m/f.py 10
  scan "$r"
  # objetivo 3 ficheros: Ana (2) y un segundo autor (1); el segundo no hereda los 3 cubiertos
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "2" ]
  [ "$(jq_py "[o['files_owned'] for o in d['modules'][0]['owners']]")" = "[2, 1]" ]
}

@test "g8: 6 ficheros con 6 owners dan BF=3 y riesgo MEDIUM (frontera MEDIUM/LOW)" {
  local r="$TMPDIR_TEST/seis"; mkrepo "$r"
  local p
  for p in a b c d e f; do commit_as "$r" "Dev$p" "$p@corp.example" "src/m/$p.py" 3; done
  scan "$r"
  [ "$(jq_py "d['modules'][0]['bus_factor']")" = "3" ]
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "MEDIUM" ]
}

@test "g8: los modulos salen ordenados por nombre aunque git ls-files los entregue en otro orden" {
  local r="$TMPDIR_TEST/orden"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example a-b/x.py 5
  commit_as "$r" Ana ana@corp.example a/c.py 5
  # git ls-files ordena por bytes: 'a-b/x.py' (0x2d) antes que 'a/c.py' (0x2f)
  scan "$r"
  [ "$(jq_py "[m['name'] for m in d['modules']]")" = "['a', 'a-b']" ]
}

@test "g8: un clon superficial avisa shallow_clone_detected; un repo completo no" {
  local r="$TMPDIR_TEST/full"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  scan "$r"
  [ "$(jq_py "d['warnings']")" = "[]" ]
  git clone -q --depth 1 "file://$r" "$TMPDIR_TEST/shallow"
  scan "$TMPDIR_TEST/shallow"
  [ "$(jq_py "d['warnings']")" = "['shallow_clone_detected:results_may_be_incomplete']" ]
}

@test "g8: generated_at esta en UTC real (no hora local ni desplazada)" {
  local r="$TMPDIR_TEST/utc"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  TZ=Asia/Tokyo scan "$r"
  run python3 - "$TMPDIR_TEST/scan.json" <<'PYEOF'
import datetime, json, sys
ts = json.load(open(sys.argv[1]))["generated_at"]
assert ts.endswith("Z"), ts
got = datetime.datetime.strptime(ts[:-1], "%Y-%m-%dT%H:%M:%S.%f")
now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
assert abs((now - got).total_seconds()) < 300, (ts, now)
PYEOF
  [ "$status" -eq 0 ]
}

@test "g8: --project fija el nombre del proyecto en el JSON; sin el, se usa el nombre del directorio" {
  local r="$TMPDIR_TEST/nombre-dir"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  scan "$r"
  [ "$(jq_py "d['project']")" = "nombre-dir" ]
  scan --project otro "$r"
  [ "$(jq_py "d['project']")" = "otro" ]
}

@test "g8: _run devuelve (1, '', 'timeout') cuando el comando excede el limite" {
  run python3 - "$REPO_ROOT/$SCRIPT" <<'PYEOF'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("bfscan", sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
assert m._run(["sleep", "5"], ".", timeout=1) == (1, "", "timeout")
rc, out, err = m._run(["definitivamente-no-existe-bf"], ".")
assert rc == 1 and out == "" and err, (rc, out, err)
PYEOF
  [ "$status" -eq 0 ]
}

@test "g8: exclusiones por defecto: vendor/, node_modules/ y *.lock fuera; vendor_client.py y vendored/ dentro" {
  local r="$TMPDIR_TEST/excl"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  commit_as "$r" Ana ana@corp.example src/m/deps.lock 5
  commit_as "$r" Ana ana@corp.example vendor/lib.py 5
  commit_as "$r" Ana ana@corp.example node_modules/x.js 5
  commit_as "$r" Ana ana@corp.example vendor_client.py 5
  commit_as "$r" Ana ana@corp.example vendored/y.py 5
  scan "$r"
  [ "$(jq_py "sorted(f['path'] for m in d['modules'] for f in m['files'])")" = "['src/m/a.py', 'vendor_client.py', 'vendored/y.py']" ]
}

@test "g8: BF_EXCLUDE_PATTERNS casa por glob sin barra final (*.gen.py) y por prefijo con barra final" {
  local r="$TMPDIR_TEST/excl2"; mkrepo "$r"
  commit_as "$r" Ana ana@corp.example src/m/a.py 5
  commit_as "$r" Ana ana@corp.example src/m/b.gen.py 5
  commit_as "$r" Ana ana@corp.example docs/x.py 5
  BF_EXCLUDE_PATTERNS="*.gen.py" scan "$r"
  [ "$(jq_py "sorted(f['path'] for m in d['modules'] for f in m['files'])")" = "['docs/x.py', 'src/m/a.py']" ]
  BF_EXCLUDE_PATTERNS="docs/" scan "$r"
  [ "$(jq_py "sorted(f['path'] for m in d['modules'] for f in m['files'])")" = "['src/m/a.py', 'src/m/b.gen.py']" ]
}

@test "g8: el resumen cuenta los modulos HIGH, y solo esos" {
  local r="$TMPDIR_TEST/high"; mkrepo "$r"
  local p
  for p in a b c d; do commit_as "$r" "Dev$p" "$p@corp.example" "src/m/$p.py" 10; done
  scan "$r"
  [ "$(jq_py "d['modules'][0]['risk_level']")" = "HIGH" ]
  [ "$(jq_py "[d['summary'][k] for k in ('critical','high','medium','low','unknown')]")" = "[0, 1, 0, 0, 0]" ]
}

# ── SE-376 S03 g8: wrapper bus-factor-scan.sh (exit codes y .gitignore) ──────────────────────

@test "g8: wrapper sin --project o con formato no soportado sale 1 y no escribe nada" {
  run bash "$REPO_ROOT/$SCAN_SH"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--project es obligatorio"* ]]
  local r="$TMPDIR_TEST/f"; mkrepo "$r"; commit_as "$r" Ana ana@corp.example src/m/a.py 5
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r" --format csv
  [ "$status" -eq 1 ]
  [[ "$output" == *"formato no soportado: csv"* ]]
  [ -z "$(ls "$BF_OUTPUT_DIR")" ]
}

@test "g8: wrapper --help y -h imprimen la ayuda y salen 1; argumento desconocido tambien" {
  local a
  for a in --help -h; do
    run bash "$REPO_ROOT/$SCAN_SH" "$a"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Usage: bus-factor-scan.sh"* ]]
  done
  run bash "$REPO_ROOT/$SCAN_SH" --nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"argumento desconocido: --nope"* ]]
}

@test "g8: wrapper con directorio inexistente o que no es repo git sale 1 sin informe" {
  run bash "$REPO_ROOT/$SCAN_SH" --project "$TMPDIR_TEST/no-existe"
  [ "$status" -eq 1 ]
  [[ "$output" == *"directorio no existe"* ]]
  mkdir -p "$TMPDIR_TEST/plano"
  run bash "$REPO_ROOT/$SCAN_SH" --project "$TMPDIR_TEST/plano"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no es un repositorio git"* ]]
  [ -z "$(ls "$BF_OUTPUT_DIR")" ]
}

@test "g8: wrapper falta el motor .py o el motor falla: sale 1 y avisa" {
  local r="$TMPDIR_TEST/m"; mkrepo "$r"; commit_as "$r" Ana ana@corp.example src/m/a.py 5
  local w="$TMPDIR_TEST/w1/scripts"; mkdir -p "$w"
  cp "$REPO_ROOT/$SCAN_SH" "$w/"
  run bash "$w/bus-factor-scan.sh" --project "$r"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no encontrado"*"bus-factor-scan.py"* ]]
  printf 'import sys\nsys.exit(3)\n' > "$w/bus-factor-scan.py"
  run bash "$w/bus-factor-scan.sh" --project "$r"
  [ "$status" -eq 1 ]
  [[ "$output" == *"el motor bus-factor-scan.py fallo"* ]]
}

@test "g8: wrapper no toca .gitignore si ya ignora output/ o su directorio; lo completa si no ignora ninguno" {
  local r="$TMPDIR_TEST/g"; mkrepo "$r"; commit_as "$r" Ana ana@corp.example src/m/a.py 5
  export BF_OUTPUT_DIR="$CLAUDE_PROJECT_DIR/output/bf"
  printf 'output/\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/.gitignore")" = "output/" ]
  printf 'otra/cosa\noutput/bf\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_PROJECT_DIR/.gitignore")" = "$(printf 'otra/cosa\noutput/bf')" ]
  printf 'node_modules/\n' > "$CLAUDE_PROJECT_DIR/.gitignore"
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r"
  [ "$status" -eq 0 ]
  [ "$(tail -n1 "$CLAUDE_PROJECT_DIR/.gitignore")" = "output/bf/" ]
}

@test "g8: wrapper sin --output escribe <proyecto>-<timestamp UTC>.json en BF_OUTPUT_DIR y con --output usa esa ruta" {
  local r="$TMPDIR_TEST/nom"; mkrepo "$r"; commit_as "$r" Ana ana@corp.example src/m/a.py 5
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r"
  [ "$status" -eq 0 ]
  [[ "$(ls "$BF_OUTPUT_DIR")" =~ ^nom-[0-9]{8}T[0-9]{6}Z\.json$ ]]
  run bash "$REPO_ROOT/$SCAN_SH" --project "$r" --output "$TMPDIR_TEST/elegido.json"
  [ "$status" -eq 0 ]
  [ "$(python3 -c "import json;print(json.load(open('$TMPDIR_TEST/elegido.json'))['project'])")" = "nom" ]
}

@test "g8: wrapper sin git en el PATH sale 1 y nombra la dependencia" {
  mkdir -p "$TMPDIR_TEST/sys"
  local b p
  for b in bash python3 dirname basename mkdir date grep cat; do
    p="$(command -v "$b")" && ln -sf "$p" "$TMPDIR_TEST/sys/$b"
  done
  PATH="$TMPDIR_TEST/sys" run "$TMPDIR_TEST/sys/bash" "$REPO_ROOT/$SCAN_SH" --project "$TMPDIR_TEST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"dependencia no encontrada: git"* ]]
}

@test "g8: wrapper sin CLAUDE_PROJECT_DIR ni BF_OUTPUT_DIR escribe en <raiz del script>/output/bus-factor" {
  local r="$TMPDIR_TEST/def"; mkrepo "$r"; commit_as "$r" Ana ana@corp.example src/m/a.py 5
  local w="$TMPDIR_TEST/w2"; mkdir -p "$w/scripts"
  cp "$REPO_ROOT/$SCAN_SH" "$REPO_ROOT/$SCRIPT" "$w/scripts/"
  run env -u CLAUDE_PROJECT_DIR -u BF_OUTPUT_DIR bash "$w/scripts/bus-factor-scan.sh" --project "$r"
  [ "$status" -eq 0 ]
  [[ "$(ls "$w/output/bus-factor")" =~ ^def-.*\.json$ ]]
}
