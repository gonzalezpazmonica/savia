#!/usr/bin/env bats
# Ref: docs/specs/SE-409-experience-to-skill-loop.spec.md — S2, AC4
# scripts/usage-report.py: candidatas a DEPRECATED por 90 días sin uso.

SCRIPT="scripts/usage-report.py"
AS_OF="2026-06-30"
OLD="2026-01-01T10:00:00Z"

setup() {
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
  export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  R="$(mktemp -d "${BATS_TEST_TMPDIR}/repo.XXXXXX")"
  mkdir -p "$R/scripts" "$R/.scm" "$R/data"
  cp "$SCRIPT" "$R/scripts/usage-report.py"
  cp scripts/derived_canon.py "$R/scripts/"
  echo 'exit 0' > "$R/scripts/derived.sh"
  git -C "$R" init -q
  registry alpha beta gamma
  add_skill "$OLD" alpha beta gamma
}

registry() {
  python3 - "$R/.scm/registry.json" "$@" <<'PY'
import json, sys
caps = [{"kind": "skill", "id": f"skill:.claude/skills/{n}/SKILL",
         "source": f".claude/skills/{n}/SKILL.md", "status": "active"} for n in sys.argv[2:]]
json.dump({"capabilities": caps}, open(sys.argv[1], "w"))
PY
}

add_skill() {
  local date="$1" n; shift
  for n in "$@"; do
    mkdir -p "$R/.claude/skills/$n"
    echo "# $n" > "$R/.claude/skills/$n/SKILL.md"
  done
  git -C "$R" add -A .claude
  GIT_AUTHOR_DATE="$date" GIT_COMMITTER_DATE="$date" git -C "$R" commit -qm "add $*"
}

use() { echo "{\"ts\":\"$2\",\"skill\":\"$1\",\"command\":\"c\",\"session_id\":\"s\"}" >> "$R/data/skill-invocations.jsonl"; }

report() { python3 "$R/scripts/usage-report.py" --as-of "$AS_OF" "$@"; }

# Registro continuo: una anotación cada 14 días desde $1 hasta AS_OF, de una
# skill ajena al registry (no altera las candidatas).
cover() {
  python3 - "${1:-$OLD}" "$AS_OF" >> "$R/data/skill-invocations.jsonl" <<'PY'
import sys
from datetime import date, timedelta
day, end = date.fromisoformat(sys.argv[1][:10]), date.fromisoformat(sys.argv[2])
while day <= end:
    print('{"ts":"%sT12:00:00Z","skill":"zz-latido"}' % day)
    day += timedelta(days=14)
PY
}

# Líneas de la sección de candidatas
candidates() { awk '/^## /{f=/Candidatas a DEPRECATED/} f && /^- /' "$R/output/usage-report.md"; }

@test "script has valid python syntax and strict exit via sys.exit" {
  run python3 -c "import ast; ast.parse(open('$SCRIPT').read())"
  [ "$status" -eq 0 ]
  grep -q 'sys.exit(main())' "$SCRIPT"
}

@test "AC4: a skill used inside the window is not a candidate, matched by skill name" {
  cover
  use alpha "$OLD"
  use beta "2026-06-01T10:00:00Z"
  run report
  [ "$status" -eq 0 ]
  [ "$(candidates)" = $'- alpha\n- gamma' ]
}

@test "AC4: negative — a log younger than the window yields no candidates" {
  use beta "2026-06-01T10:00:00Z"
  run report
  [ "$status" -eq 0 ]
  grep -q 'No determinable' "$R/output/usage-report.md"
  [ -z "$(candidates)" ]
  [[ "$output" == *"no determinable"* ]]
}

@test "AC4: negative — missing log yields no candidates" {
  run report
  [ "$status" -eq 0 ]
  grep -q 'No determinable' "$R/output/usage-report.md"
  [ -z "$(candidates)" ]
}

@test "AC4: negative — empty log file yields no candidates" {
  : > "$R/data/skill-invocations.jsonl"
  run report
  [ "$status" -eq 0 ]
  [ -z "$(candidates)" ]
}

# Sin candidatas: el informe lo declara y la sección queda vacía
undetermined() {
  [ "$status" -eq 0 ]
  [[ "$output" == *"no determinable"* ]]
  grep -q 'No determinable' "$R/output/usage-report.md"
  [ -z "$(candidates)" ]
}

@test "AC4: negative — one old entry and nothing after yields no candidates" {
  use beta "2026-01-01T10:00:00Z"
  run report
  undetermined
}

@test "AC4: negative — a log that stopped before as-of yields no candidates" {
  AS_OF="2026-05-30" cover
  run report
  undetermined
}

@test "AC4: negative — a hole inside the window yields no candidates" {
  use alpha "$OLD"
  for d in 04-10 04-24 05-08 06-05 06-19; do use zz "2026-${d}T12:00:00Z"; done
  run report
  undetermined
}

@test "AC4: negative — a hole at the start of the window yields no candidates" {
  use alpha "$OLD"
  cover "2026-04-16"
  run report
  undetermined
}

@test "AC4: negative — no activity inside a window shorter than the gap yields no candidates" {
  use alpha "2026-06-20T10:00:00Z"
  run report --days 7
  undetermined
}

@test "edge: a gap of exactly 14 days is covered, 15 is not; the limit is shown" {
  use alpha "$OLD"
  for d in 04-15 04-29 05-13 05-27 06-10 06-24; do use zz "2026-${d}T12:00:00Z"; done
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" == *beta* ]]
  grep -q 'hueco máximo admitido: 14 días' "$R/output/usage-report.md"
  sed -i 's/2026-05-13/2026-05-14/' "$R/data/skill-invocations.jsonl"
  run report
  undetermined
  grep -q 'hueco máximo admitido: 14 días' "$R/output/usage-report.md"
}

# Sin catálogo que evaluar: error, nunca «0 candidatas»
no_registry() {
  [ "$status" -eq 2 ]
  [[ "$output" == *"No determinable"* ]]
  [[ "$output" != *"0 candidatas"* ]]
  [ ! -e "$R/output/usage-report.md" ]
}

@test "negative: a missing registry that cannot be generated is an error" {
  cover
  mv "$R/.scm/registry.json" "$R/registry.away"
  run report
  no_registry
  [[ "$output" == *"derived.sh ensure"* ]]
}

@test "negative: a failing derived.sh is an error even with a registry on disk" {
  cover
  echo 'exit 1' > "$R/scripts/derived.sh"
  run report
  no_registry
}

@test "negative: a registry with zero active skills is an error" {
  cover
  registry
  run report
  no_registry
}

@test "edge: a missing registry is generated by derived.sh ensure before reading" {
  cover
  mv "$R/.scm/registry.json" "$R/registry.away"
  echo 'cp registry.away .scm/registry.json' > "$R/scripts/derived.sh"
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" == *alpha* ]]
}

@test "edge: boundary — a use exactly 90 days before as-of still counts" {
  cover
  use alpha "$OLD"
  use beta "2026-04-01T00:00:00Z"
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" == *alpha* ]]
  [[ "$(candidates)" != *beta* ]]
}

@test "edge: a skill added inside the window is not a candidate" {
  registry alpha beta gamma fresh
  cover
  add_skill "2026-06-10T10:00:00Z" fresh
  use alpha "$OLD"
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" != *fresh* ]]
  grep -q 'fresh' "$R/output/usage-report.md"
}

@test "edge: a skill with unknown age (never committed) is not a candidate" {
  registry alpha beta gamma ghost
  cover
  use alpha "$OLD"
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" != *ghost* ]]
}

@test "edge: a record written by skill-feedback-log.sh (timestamp field) is read" {
  logger="$PWD/scripts/skill-feedback-log.sh"
  (cd "$R" && bash "$logger" --skill beta --command c --outcome success)
  run python3 "$R/scripts/usage-report.py"
  [ "$status" -eq 0 ]
  grep -q '^| beta | 1 |' "$R/output/usage-report.md"
  grep -q 'Líneas ilegibles o sin fecha: 0' "$R/output/usage-report.md"
}

@test "edge: a record with invalid ts protects its skill and is counted" {
  cover
  use alpha "$OLD"
  use beta "not-a-date"
  echo 'esto no es json' >> "$R/data/skill-invocations.jsonl"
  run report
  [ "$status" -eq 0 ]
  [[ "$(candidates)" != *beta* ]]
  grep -q 'Líneas ilegibles o sin fecha: 2' "$R/output/usage-report.md"
}

@test "AC4: reproducible — same inputs give byte-identical report, records after as-of ignored" {
  cover
  use alpha "$OLD"
  report >/dev/null
  cp "$R/output/usage-report.md" "$R/first.md"
  use gamma "2026-12-01T10:00:00Z"
  report >/dev/null
  cmp "$R/first.md" "$R/output/usage-report.md"
}

@test "AC4: deletes and modifies nothing outside output/" {
  cover
  use alpha "$OLD"
  before="$(cd "$R" && find . -type f -not -path './output/*' -not -path './.git/*' -exec sha256sum {} + | sort)"
  report >/dev/null
  after="$(cd "$R" && find . -type f -not -path './output/*' -not -path './.git/*' -exec sha256sum {} + | sort)"
  [[ "$(candidates)" == *alpha* ]]
  [ "$before" = "$after" ]
}

@test "negative: invalid --days and --as-of are rejected" {
  run report --days 0
  [ "$status" -eq 2 ]
  run python3 "$R/scripts/usage-report.py" --as-of ayer
  [ "$status" -eq 2 ]
}

unit() {
  python3 - "$SCRIPT" <<PY
import importlib.util, sys
spec = importlib.util.spec_from_file_location("usage_report", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
$1
PY
}

teardown() { rm -rf "${R:?}"; }

@test "unit: read_jsonl counts invalid lines, day_of rejects bad dates" {
  printf '%s\n' '{"skill":"a"}' '[1]' 'roto' > "$R/log.jsonl"
  run unit "assert m.read_jsonl('$R/log.jsonl') == ([{'skill': 'a'}], 2)
assert m.day_of('2026-01-01T23:30:00-02:00').isoformat() == '2026-01-02'
assert m.day_of('ayer') is None and m.day_of(None) is None"
  [ "$status" -eq 0 ]
}

@test "unit: registry_skills skips deprecated; added_days fails closed without history" {
  python3 - "$R/.scm/registry.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["capabilities"][0]["status"] = "deprecated"
json.dump(d, open(sys.argv[1], "w"))
PY
  run unit "assert sorted(m.registry_skills('$R')) == ['beta', 'gamma']
assert m.added_days('$R', ['nope']) == {}
assert m.positive('3') == 3 and callable(m.main)"
  [ "$status" -eq 0 ]
}

@test "consumer: the skill lifecycle rule runs the report" {
  grep -q 'scripts/usage-report.py' docs/rules/domain/skill-lifecycle.md
}

@test "consumer: the rule attributes archival candidates to the report, not to hub-audit" {
  run grep -c 'hub-audit.*archival' docs/rules/domain/skill-lifecycle.md
  [ "$output" = "0" ]
  grep -q '^- \*\*usage-report\*\*: detecta skills candidatos a archival' \
    docs/rules/domain/skill-lifecycle.md
}
