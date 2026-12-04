#!/usr/bin/env bats

SCRIPT="${MERGE_SPRINT_SCRIPT:-scripts/merge-sprint.sh}"
RISK_TIER="${RISK_TIER_SCRIPT:-scripts/risk-tier.py}"

setup() {
  T="$(mktemp -d)"
  export MERGE_SPRINT_HOME="$T/state" MERGE_SPRINT_POLICY="$T/policy" REPO=owner/repo
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\nexternal_model=test-model\nexternal_max_per_day=4\nexternal_timeout_min=1\n' > "$MERGE_SPRINT_POLICY"
  mkdir -p "$T/bin"
  cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
[[ " $* " != *" --slurp "* ]] || { echo 'unknown flag: --slurp' >&2; exit 2; }
case "$*" in
  *'pr view 7 '* ) if [[ "$*" == *'--jq .headRefOid'* ]]; then printf '%s\n' "${HEAD_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"; else printf '{"author":{"login":"author"},"headRefOid":"%s"}\n' "${HEAD_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"; fi ;;
  *'pulls/7/files'*)
    if [[ "${GH_MISSING_PREVIOUS:-0}" == 1 ]]; then printf '?\tdocs/new-name.md\t\n'
    elif [[ "${GH_TIER4:-0}" == 1 ]]; then printf 'M\tinfra/service.tf\t\n'
    elif [[ "${GH_RENAME:-0}" == 1 ]]; then printf 'R100\tscripts/merge-sprint.sh\tdocs/new-name.md\n'
    else printf 'M\tsrc/file.py\t\n'; fi ;;
  *'pr diff 7 '* ) printf 'diff --git a/infra/service.tf b/infra/service.tf\n+resource "x" {}\n' ;;
  *'pulls/7/reviews'*)
    if [[ "${CHANGES_REQUESTED:-0}" == 1 ]]; then printf '{"id":42,"commit_id":"%s","state":"CHANGES_REQUESTED","user":{"login":"blocker"}}\n' "${REVIEW_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"; fi ;;
  *'pulls/7/reviews'*) printf '[{"id":41,"commit_id":"%s","state":"%s","user":{"login":"%s"}}]\n' "${REVIEW_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" "${REVIEW_STATE:-APPROVED}" "${REVIEWER:-reviewer}" ;;
  'api user') printf '{"login":"sprint"}\n' ;;
  *"users/${REVIEWER:-reviewer}"*) printf '{"type":"%s"}\n' "${USER_TYPE:-User}" ;;
  *'collaborators/'*) printf '{"permission":"%s"}\n' "${PERMISSION:-write}" ;;
  *'check-runs'*) printf 'CI\tcompleted\t%s\n' "${CI_CONCLUSION:-success}" ;;
  *) exit 2 ;;
esac
EOF
  chmod +x "$T/bin/gh"
  export GH="$T/bin/gh" PATH="$T/bin:$PATH" MERGE_SPRINT_ORCHESTRATOR="orchestrator"
}

teardown() { rm -rf "$T"; }

seed_approve() {
  mkdir -p "$MERGE_SPRINT_HOME/external"
  python3 - "$MERGE_SPRINT_HOME" <<'PY'
import hashlib,json,os,sys
root=sys.argv[1]; sha="a"*40; report=os.path.join(root,"external","7-"+sha+"-approve.json")
directory=os.path.join(root,"external","7-"+sha+"-test"); os.makedirs(directory,mode=0o700,exist_ok=True); os.chmod(directory,0o700); report=os.path.join(directory,"report.json")
doc={"verdict":"APPROVE","pr":7,"sha":sha,"p0":0,"p1":0,"p2":0,"p2_blocking":0,"findings":[],"provider":"codex-cli","reviewer":"codex"}
open(report,"w").write(json.dumps(doc)); os.chmod(report,0o600)
body={"pr":7,"sha":sha,"verdict":"APPROVE","report":report,"reviewer":"codex","report_sha256":hashlib.sha256(open(report,"rb").read()).hexdigest()}
line=json.dumps(dict(body,prev="genesis"),sort_keys=True,separators=(",",":"))+"\n"
open(os.path.join(root,"external.jsonl"),"w").write(line)
PY
}

@test "acepta APPROVE de Codex ligado al SHA exacto y con CI verde" {
  seed_approve
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 0 ]
}

@test "rechaza un registro externo añadido a mano sin informe controlado" {
  mkdir -p "$MERGE_SPRINT_HOME/external"
  printf '{"pr":7,"sha":"%s","verdict":"APPROVE","report":"%s/external/missing.json","report_sha256":"bad","prev":"genesis"}\n' "$(printf 'a%.0s' {1..40})" "$MERGE_SPRINT_HOME" > "$MERGE_SPRINT_HOME/external.jsonl"
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "rechaza aprobación ligada a otro SHA" {
  export REVIEW_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  seed_approve
  export HEAD_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "cualquier cabeza nueva requiere OK ligado al nuevo SHA" {
  export HEAD_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  seed_approve
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
  [[ "$output" == *"SHA no es la cabeza vigente"* ]]
}

@test "rechaza P2 bloqueante registrado como revisión ordinaria" {
  printf 'VERDICT: APPROVE pr=7 sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa role=correctness tier=4 reviewer=reviewer author=author p0=0 p1=0 p2=1 p2_blocking=1\n' > "$T/review.md"
  run bash "$SCRIPT" review-register 7 "$T/review.md"
  [ "$status" -eq 0 ]
  grep -q '"verdict":"HOLD"' "$MERGE_SPRINT_HOME/reviews.jsonl"
}

@test "rechaza una PR que toca una ruta del núcleo" {
  export GH_RENAME=1
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "gh simulada rechaza --slurp y renombrar merge-sprint sigue siendo núcleo" {
  export GH_RENAME=1
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
  [[ "$output" == *"sin OK externo válido"* ]]
}

@test "renombrado sin previous_filename falla cerrado como núcleo y tier 4" {
  export GH_MISSING_PREVIOUS=1
  run bash "$SCRIPT" external-review 7
  [ "$status" -eq 3 ]
  [[ "$output" == *"external-review no revisa núcleo"* ]]
}

@test "registro externo ilegible falla cerrado" {
  mkdir -p "$MERGE_SPRINT_HOME"
  printf 'not-json\n' > "$MERGE_SPRINT_HOME/external.jsonl"
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 4 ]
}

@test "modo de prueba con CLI externo sustituido no permite ejecutar run" {
  export MERGE_SPRINT_TEST_MODE=1
  run bash "$SCRIPT" run
  [ "$status" -eq 3 ]
  [[ "$output" == *"modo de prueba no puede fusionar"* ]]
}

@test "external-review ejecuta el CLI Codex y registra un APPROVE validado para el head" {
  export GH_TIER4=1 MERGE_SPRINT_TEST_MODE=1
  for role in correctness security; do
    printf 'VERDICT: APPROVE pr=7 sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa role=%s tier=4 reviewer=reviewer author=author p0=0 p1=0 p2=0 p2_blocking=0\n' "$role" > "$T/$role.md"
    run bash "$SCRIPT" review-register 7 "$T/$role.md"
    [ "$status" -eq 0 ]
  done
  cat > "$T/bin/codex" <<'EOF'
#!/usr/bin/env bash
touch "$T/codex-invoked"
out=
while (($#)); do if [[ "$1" == -o ]]; then out="$2"; shift 2; else shift; fi; done
printf '{"verdict":"%s","pr":7,"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","p0":0,"p1":%s,"p2":0,"p2_blocking":0,"findings":[]}\n' "${CODEX_VERDICT:-APPROVE}" "${CODEX_P1:-0}" > "$out"
[[ "${CODEX_THREAD:-1}" == 1 ]] && printf '{"type":"thread.started","thread_id":"test-thread"}\n'
EOF
  chmod +x "$T/bin/codex"
  export MERGE_SPRINT_EXTERNAL_BIN="$T/bin/codex"
  run bash "$SCRIPT" external-review 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"APPROVE p0=0 p1=0 p2=0"* ]]
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 0 ]
}

@test "external-review tier menor que 4 sale sin invocar Codex" {
  export MERGE_SPRINT_TEST_MODE=1 MERGE_SPRINT_EXTERNAL_BIN="$T/bin/codex"
  run bash "$SCRIPT" external-review 7
  [ "$status" -eq 3 ]
  [ ! -e "$T/codex-invoked" ]
}

@test "APPROVE con P1 se registra como HOLD y no sirve para external-check" {
  export GH_TIER4=1 MERGE_SPRINT_TEST_MODE=1 CODEX_P1=1
  for role in correctness security; do
    printf 'VERDICT: APPROVE pr=7 sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa role=%s tier=4 reviewer=reviewer author=author p0=0 p1=0 p2=0 p2_blocking=0\n' "$role" > "$T/$role.md"
    run bash "$SCRIPT" review-register 7 "$T/$role.md"
  done
  cat > "$T/bin/codex" <<'EOF'
#!/usr/bin/env bash
touch "$T/codex-invoked"
out=
while (($#)); do if [[ "$1" == -o ]]; then out="$2"; shift 2; else shift; fi; done
printf '{"verdict":"APPROVE","pr":7,"sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","p0":0,"p1":1,"p2":0,"p2_blocking":0,"findings":[]}\n' > "$out"
printf '{"type":"thread.started","thread_id":"test-thread"}\n'
EOF
  chmod +x "$T/bin/codex"; export MERGE_SPRINT_EXTERNAL_BIN="$T/bin/codex"
  run bash "$SCRIPT" external-review 7
  [ "$status" -eq 0 ]
  [[ "$output" == *"HOLD p0=0 p1=1"* ]]
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "rechaza revisión humana si cualquier check-run no termina en success" {
  export CI_CONCLUSION=neutral
  seed_approve
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "CHANGES_REQUESTED vigente bloquea aunque Codex haya aprobado" {
  seed_approve
  export CHANGES_REQUESTED=1
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "risk-tier marca el núcleo y fuerza tier 4" {
  run python3 "$RISK_TIER" --diff "opencode.json" --base HEAD --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"tier": 4'* && "$output" == *'"core": true'* && "$output" == *'"class": "4-core"'* ]]
}

@test "risk-tier considera la ruta antigua en renombrados y borrados" {
  run python3 "$RISK_TIER" --name-status $'R100\tscripts/merge-sprint.sh\tdocs/new-name.md' --base HEAD --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"core": true'* ]]
  run python3 "$RISK_TIER" --name-status $'D\topencode.json' --base HEAD --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"tier": 4'* && "$output" == *'"core": true'* ]]
}

@test "risk-tier trata name-status ilegible como núcleo y tier 4" {
  run python3 "$RISK_TIER" --name-status $'X\tscripts/merge-sprint.sh' --base HEAD --json
  [ "$status" -eq 0 ]
  [[ "$output" == *'"tier": 4'* && "$output" == *'"core": true'* ]]
}
