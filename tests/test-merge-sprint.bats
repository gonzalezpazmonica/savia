#!/usr/bin/env bats
# Ref: docs/specs/SE-433-merge-sprint.spec.md · docs/rules/domain/autonomous-safety-merge-sprint.md
# Tests de scripts/merge-sprint.sh con un gh falso: nunca toca GitHub.

SCRIPT="scripts/merge-sprint.sh"
load helpers/merge-sprint-unguarded
load helpers/merge-sprint-codex

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0   # los tests v1 no re-sincronizan; los v2 lo activan con v2_repo
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\ndelegation_policy_sha256=\n' > "$MERGE_SPRINT_POLICY"
  MERGE_SPRINT_FIXED_APPROVAL="$PWD/config/merge-sprint-approval-policy.json"
  if [[ -f "$MERGE_SPRINT_FIXED_APPROVAL" ]]; then cp -p "$MERGE_SPRINT_FIXED_APPROVAL" "$TMPDIR_T/original-approval-policy.json"; fi
  rm -f "$MERGE_SPRINT_FIXED_APPROVAL"
  export FAKE="$TMPDIR_T/fake"; mkdir -p "$FAKE" "$TMPDIR_T/bin"
  # gh falso: estado en $FAKE/<pr>.{head,files,checks,state,base,repo,reopens,on_merge}, $FAKE/main_ci,
  # $FAKE/required (checks obligatorios de main), log de merges en $FAKE/merged y de llamadas en $FAKE/calls
  cat > "$TMPDIR_T/bin/gh" <<'EOF'
#!/usr/bin/env bash
F="$FAKE"; a="$*"; echo "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") ls "$F" | sed -n 's/^\([0-9]*\)\.head$/\1/p' | while read -r n; do [[ "$(cat "$F/$n.state" 2>/dev/null || echo OPEN)" == OPEN ]] && echo "$n"; done | sort -n ;;
  "pr view")
    n=$3
    case "$a" in
      *headRefOid*) if [[ -f "$F/$n.branch" ]]; then git --git-dir="$BARE" rev-parse "refs/heads/$(cat "$F/$n.branch")"; else cat "$F/$n.head"; fi ;;
      *headRefName*) cat "$F/$n.branch" ;;
      *baseRefName*) cat "$F/$n.base" 2>/dev/null || echo main ;;
      *headRepository*) cat "$F/$n.repo" 2>/dev/null || echo owner/repo ;;
      *mergeStateStatus*) cat "$F/$n.mss" 2>/dev/null || echo CLEAN ;;
      *isDraft*) cat "$F/$n.draft" 2>/dev/null || echo true ;;
      *mergedBy*) cat "$F/$n.merged_by" 2>/dev/null || echo executor ;;
      *mergeCommit*) [[ -f "$F/$n.on_mc" ]] && bash "$F/$n.on_mc"; [[ -f "$F/$n.mc_fail" ]] && exit 1; printf 'c%039d\n' "$n" ;;
      *state*) [[ -f "$F/$n.state_fail" ]] && exit 1
               [[ "$a" == *"-q .state"* && -f "$F/$n.on_f5state" ]] && bash "$F/$n.on_f5state"   # consulta de f5-state.sh
               cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks") printf 'CI\t%s\n' "$(cat "$F/$3.checks" 2>/dev/null || echo pass)"; [[ -f "$F/$3.on_checks" ]] && bash "$F/$3.on_checks" ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "pr edit") exit 1 ;;   # como en GitHub desde la deprecación de Projects (classic)
  "label list") cat "$F/labels" 2>/dev/null ;;
  "pr merge") # rama protegida «al día»: rechaza el merge si main no está integrada en la rama del PR
              if [[ -f "$F/$3.require_uptodate" ]] && ! git --git-dir="$BARE" merge-base --is-ancestor refs/heads/main "refs/heads/$(cat "$F/$3.branch")"; then
                echo BEHIND > "$F/$3.mss"; exit 1; fi
              if [[ -f "$F/$3.reject" ]]; then n=$(cat "$F/$3.reject"); (( n > 0 )) && { echo $((n-1)) > "$F/$3.reject"; exit 1; }; fi
              echo "$3" >> "$F/merged"; echo MERGED > "$F/$3.state"
              [[ -f "$F/$3.on_merge" ]] && GHPPID=$PPID bash "$F/$3.on_merge"; exit 0 ;;
  *)
    case "$a" in
      api*protection/required_status_checks*) cat "$F/required" 2>/dev/null ;;
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*pulls/*/reviews*) n=$(sed -E 's|.*/pulls/([0-9]+)/reviews.*|\1|' <<<"$a"); [[ ! -f "$F/$n.reviews" ]] || cat "$F/$n.reviews" ;;
      api*/issues/*/events*) n=$(sed -E 's|.*/issues/([0-9]+)/events.*|\1|' <<<"$a"); cat "$F/$n.reopens" 2>/dev/null || echo 0 ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;
      api*check-runs*) cat "$F/main_ci" 2>/dev/null || echo pass ;;
      "api graphql"*isInMergeQueue*) echo false ;;   # sin cola de GitHub: ninguna PR está dentro
      "api user"*) echo executor ;;
      "api -X POST repos/"*"/issues/"*"/labels"*|"api -X DELETE repos/"*"/issues/"*"/labels/"*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
esac
EOF
  chmod +x "$TMPDIR_T/bin/gh"; export GH="$TMPDIR_T/bin/gh"; export PATH="$TMPDIR_T/bin:$PATH"
  echo CI > "$FAKE/required"
  # Repo git temporal con remoto bare: origin/main lleva el ejecutor y el clasificador de este árbol
  export BARE="$TMPDIR_T/origin.git"; git init -q --bare "$BARE"
  export MERGE_SPRINT_GIT_ROOT="$TMPDIR_T/clone"
  git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.email t@t; git -C "$MERGE_SPRINT_GIT_ROOT" config user.name t
  git -C "$MERGE_SPRINT_GIT_ROOT" config commit.gpgsign false
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  ms_unguarded_root "$TMPDIR_T/uroot" || return 1; SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"   # copia sin guardas: ver tests/helpers
  cp "$SCRIPT" scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/a.txt"; G add a.txt scripts; G commit -qm base; G branch -M main; G push -q origin main
}

G() { git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }

teardown() {
  rm -f "$MERGE_SPRINT_FIXED_APPROVAL"
  [[ ! -f "$TMPDIR_T/original-approval-policy.json" ]] || cp -p "$TMPDIR_T/original-approval-policy.json" "$MERGE_SPRINT_FIXED_APPROVAL"
  rm -rf "$TMPDIR_T"
}

sha_of() { printf '%040d' "$1" | tr 0 a; }

mkpr() {  # mkpr <n> <ficheros>
  sha_of "$1" > "$FAKE/$1.head"; echo "$2" > "$FAKE/$1.files"
}

review() {  # review <n> <verdict> <role> [reviewer] [p1]
  local f="$TMPDIR_T/rev-$1-$3.md"
  echo "VERDICT: $2 pr=$1 sha=$(sha_of "$1") role=$3 tier=2 reviewer=${4:-rev-agent} author=impl-agent p0=0 p1=${5:-0} p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register "$1" "$f" || return $?
  # Codex (todos los tiers, 2026-12-10): el APPROVE de correctness trae su recibo de Codex; CODEX_FIXTURE=0 lo omite.
  if [[ "$2" == APPROVE && "$3" == correctness && "${CODEX_FIXTURE:-1}" == 1 ]]; then codex_approve "$1" "$(sha_of "$1")"; fi
}

regrant() {  # grant nuevo sobre el mismo manifiesto: un sprint parado solo se reanuda así
  bash "$SCRIPT" grant "$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)" >/dev/null
}

plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ] || { echo "plan falló ($status): $output"; return 1; }
  local d; d=$(echo "$output" | sed -n 's/^digest: //p')
  run bash "$SCRIPT" grant "$d"; [ "$status" -eq 0 ]
}

write_delegation_fixture() {
  python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant >/dev/null
  cp "$TMPDIR_T/delegation/config.json" "$MERGE_SPRINT_FIXED_APPROVAL"
}

enable_delegation() {
  if [[ -f "$TMPDIR_T/delegation/config.json" ]]; then
    cp "$TMPDIR_T/delegation/config.json" "$MERGE_SPRINT_FIXED_APPROVAL"
  else
    write_delegation_fixture
  fi
  python3 - "$MERGE_SPRINT_POLICY" "$(sha256sum "$MERGE_SPRINT_FIXED_APPROVAL" | cut -d' ' -f1)" <<'PY'
import sys
path,digest=sys.argv[1:]
text=open(path).read()
open(path,"w").write(text.replace("delegation_policy_sha256=\n", f"delegation_policy_sha256={digest}\n"))
PY
}

external_approve() {  # recibo de Codex ligado a la cabeza actual, para integración tier 4
  python3 - "$MERGE_SPRINT_HOME" "$1" "$(cat "$FAKE/$1.head")" <<'PY'
import hashlib,json,os,sys
root,pr,sha=sys.argv[1],int(sys.argv[2]),sys.argv[3]
directory=os.path.join(root,"external",f"{pr}-{sha}-test"); os.makedirs(directory,mode=0o700,exist_ok=True); os.chmod(directory,0o700)
report=os.path.join(directory,"report.json")
doc={"verdict":"APPROVE","pr":pr,"sha":sha,"p0":0,"p1":0,"p2":0,"p2_blocking":0,"findings":[],"provider":"codex-cli","reviewer":"codex"}
with open(report,"w") as f: json.dump(doc,f,sort_keys=True)
os.chmod(report,0o600)
prompt=os.path.join(directory,"prompt.txt")
with open(prompt,"w") as f: f.write("frozen prompt\n")
os.chmod(prompt,0o600)
entry={"pr":pr,"sha":sha,"verdict":"APPROVE","report":report,"reviewer":"codex","report_sha256":hashlib.sha256(open(report,"rb").read()).hexdigest(),"prompt_sha256":hashlib.sha256(open(prompt,"rb").read()).hexdigest(),"cli_version":"codex-cli 0.1.0","cli_bin":"/bin/false"}
reg=os.path.join(root,"external.jsonl"); prev="genesis"
if os.path.exists(reg) and os.path.getsize(reg): prev=hashlib.sha256(open(reg,"rb").read().splitlines(keepends=True)[-1]).hexdigest()
line=json.dumps(dict(entry,prev=prev),sort_keys=True,separators=(",",":"))+"\n"
with open(reg,"a") as f: f.write(line)
PY
}

tier4_setup() {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  mkpr "$1" infra/tier4.py
  review "$1" APPROVE correctness
  review "$1" APPROVE security
  external_approve "$1"
}

@test "script es bash estricto (set -uo pipefail)" {
  grep -q 'set -uo pipefail' "$SCRIPT"
}

@test "positivo: PR revisado APPROVE con CI verde se mergea y queda en el ledger" {
  mkpr 10 "scripts/foo.sh"; review 10 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 10 "$FAKE/merged"
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 0 ]
}

@test "AC-D8 delegación verificada ejecuta sin grant por lote, anota recibo y respeta el tope diario" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  mkpr 31 "docs/a.md"; mkpr 32 "docs/b.md"; mkpr 33 "docs/c.md"
  review 31 APPROVE correctness; review 32 APPROVE correctness; review 33 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"delegación vigente"* ]]
  run python3 -c 'import os,sys; assert not os.path.exists(sys.argv[1])' "$MERGE_SPRINT_HOME/grant.json"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$FAKE/merged")" = "31,32" ]
  [ "$(grep -c '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 2 ]
  run python3 -c 'import json,sys; rows=list(map(json.loads,open(sys.argv[1]))); assert sum(r.get("event")=="MERGED" and r.get("delegation_receipt","").startswith("github:") for r in rows)==2' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 0 ]
}

@test "P1: una política de aprobación fabricada en el entorno no convierte plan ni run en delegados" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  export MERGE_SPRINT_APPROVAL_POLICY="$TMPDIR_T/delegation/config.json"
  mkpr 30 "docs/env-policy.md"; review 30 APPROVE correctness

  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" != *"delegación vigente"* ]]
  run python3 -c 'import json,sys; assert "delegation" not in json.load(open(sys.argv[1]))' \
    "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]

  run bash "$SCRIPT" run
  [ "$status" -eq 3 ]
  [[ "$output" == *"sin grant ni delegación vigente"* ]]
  [ ! -f "$FAKE/merged" ]
}

@test "AC-D5 plan delegado excluye el núcleo SE-362 y las excepciones con motivo" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  mkpr 34 "scripts/merge-sprint.sh"; mkpr 35 "config/guard-allow-corpus.json"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"excluida PR 34: nucleo_SE-362"* ]]
  [[ "$output" == *"excluida PR 35: excepcion_SE-362"* ]]
  run python3 -c 'import json,sys; ns=[p["pr"] for p in json.load(open(sys.argv[1]))["prs"]]; assert 34 not in ns and 35 not in ns' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
}

@test "AC-D6 tier 4 no núcleo sin revisión de Codex no entra en plan delegado" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  export CODEX_FIXTURE=0   # este caso prueba la ausencia de Codex
  mkpr 36 "infra/example.tf"; review 36 APPROVE correctness rev-correctness; review 36 APPROVE security rev-security
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"excluida PR 36: falta APPROVE de Codex sobre SHA exacto"* ]]
  run python3 -c 'import json,sys; assert 36 not in [p["pr"] for p in json.load(open(sys.argv[1]))["prs"]]' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
}

@test "AC-D6 tier 3 exige correctness y security de revisoras independientes" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  mkpr 40 "scripts/auth-helper.py"
  review 40 APPROVE correctness independent-reviewer
  review 40 APPROVE security Independent-Reviewer
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"excluida PR 40: sin revisión válida"* ]]
  run python3 -c 'import json,sys; assert 40 not in [p["pr"] for p in json.load(open(sys.argv[1]))["prs"]]' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
}

@test "AC-D6 CHANGES_REQUESTED vigente de GitHub bloquea la fusión delegada" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  mkpr 37 "docs/approved.md"; review 37 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  cat > "$FAKE/37.reviews" <<EOF
{"user":{"login":"independent-reviewer"},"state":"CHANGES_REQUESTED","commit_id":"$(cat "$FAKE/37.head")","submitted_at":"2026-12-05T00:00:00Z"}
EOF
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  run python3 -c 'import os,sys; assert not os.path.exists(sys.argv[1])' "$FAKE/merged"
  [ "$status" -eq 0 ]
  grep -q '"reason":"changes_requested"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-D3 revocación durante la espera de CI impide el merge pendiente" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$TMPDIR_T/delegation" grant
  [ "$status" -eq 0 ]
  enable_delegation
  mkpr 38 "docs/revoke-race.md"; review 38 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  printf 'python3 tests/fixtures/merge-sprint-delegation-receipt.py "%s/delegation" revoke\n' "$TMPDIR_T" > "$FAKE/38.on_checks"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  run python3 -c 'import os,sys; assert not os.path.exists(sys.argv[1])' "$FAKE/merged"
  [ "$status" -eq 0 ]
  grep -q 'delegacion_revocada' "$MERGE_SPRINT_HOME/STOP"
}

@test "positivo: serie ascendente aunque se registren en otro orden" {
  mkpr 12 "scripts/b.sh"; mkpr 11 "scripts/a.sh"
  review 12 APPROVE correctness; review 11 APPROVE correctness
  plan_and_grant
  bash "$SCRIPT" run
  [ "$(paste -sd, "$FAKE/merged")" = "11,12" ]
}

@test "reject: revisor igual al orquestador o al autor no se registra" {
  mkpr 13 "scripts/c.sh"
  run review 13 APPROVE correctness savia-orchestrator
  [ "$status" -ne 0 ]
  run review 13 APPROVE correctness impl-agent
  [ "$status" -ne 0 ]
}

@test "invalid: primera línea sin gramática VERDICT se rechaza" {
  mkpr 14 "scripts/d.sh"; echo "APTO — todo bien" > "$TMPDIR_T/r.md"
  run bash "$SCRIPT" review-register 14 "$TMPDIR_T/r.md"
  [ "$status" -eq 3 ]
}

@test "block: APPROVE con p1>0 cuenta como HOLD y el PR no entra en el manifiesto" {
  mkpr 15 "scripts/e.sh"; review 15 APPROVE correctness rev-agent 1
  run bash "$SCRIPT" plan
  [[ "$output" != *"#15"* ]]
}

@test "block: un HOLD previo excluye aunque luego haya APPROVE" {
  mkpr 16 "scripts/f.sh"; review 16 HOLD correctness; review 16 APPROVE correctness rev-b
  run bash "$SCRIPT" plan
  [[ "$output" != *"#16"* ]]
}

@test "block: tier 3 sin revisión de seguridad no entra; con ella sí" {
  mkpr 17 "scripts/auth-helper.sh"
  review 17 APPROVE correctness
  run bash "$SCRIPT" plan
  [[ "$output" != *"#17"* ]]
  review 17 APPROVE security rev-sec
  run bash "$SCRIPT" plan
  [[ "$output" == *"#17(t3)"* ]]
}

@test "SE-362 tier 4 integration plan requiere recibo Codex del SHA actual" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  export CODEX_FIXTURE=0   # el recibo de Codex llega después, con external_approve
  mkpr 38 infra/tier4.py; review 38 APPROVE correctness; review 38 APPROVE security
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" != *"#38(t4)"* ]]
  external_approve 38
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"#38(t4)"* ]]
}

@test "SE-362 tier 4 integration run fusiona solo con APPROVE de Codex y CI verde" {
  tier4_setup 39
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 39 "$FAKE/merged"
}

@test "SE-362 tier 4 integration merge_at revalida el recibo después de CI" {
  tier4_setup 45
  plan_and_grant
  printf 'printf "" > "%s/external.jsonl"\n' "$MERGE_SPRINT_HOME" > "$FAKE/45.on_checks"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"tier4_gate"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "boundary: tier 4 (gobernanza) nunca entra en el manifiesto" {
  mkpr 18 "config/merge-sprint-policy.conf"; review 18 APPROVE correctness; review 18 APPROVE security rev-sec
  run bash "$SCRIPT" plan
  [[ "$output" != *"#18"* ]]
}

@test "boundary: la raíz de confianza del grant de merge (SE-343) es tier 4 y nunca entra en el manifiesto" {
  # Antes: firmantes tier 3 y operator-grant.sh tier 2, mergeables con dos APPROVE de agentes.
  mkpr 31 "config/operator-grant-signers"; mkpr 32 "scripts/operator-grant.sh"; mkpr 33 "scripts/push-pr.sh"
  mkpr 34 "scripts/operator-grant-helper.sh"
  for n in 31 32 33 34; do review $n APPROVE correctness; review $n APPROVE security rev-sec; done
  run bash "$SCRIPT" plan
  [[ "$output" != *"#31"* && "$output" != *"#32"* && "$output" != *"#33"* ]]
  # Control: un script vecino (tier 2) sí entra, así que el plan se ejecutó.
  [[ "$output" == *"#34(t2)"* ]]
}

@test "boundary: el plano de control (SE-498, config/control/**) es tier 4 y nunca entra en el manifiesto" {
  # Una aprobación de resume solo llega a main por fusión manual de la operadora (R6.1).
  mkpr 35 "config/control/resume/1-2-0123456789abcdef.json"; mkpr 36 "config/control/operator.json"
  mkpr 37 "scripts/control-helper.sh"
  for n in 35 36 37; do review $n APPROVE correctness; review $n APPROVE security rev-sec; done
  run bash "$SCRIPT" plan
  [[ "$output" != *"#35"* && "$output" != *"#36"* ]]
  [[ "$output" == *"#37(t2)"* ]]
}

@test "fail: CI roja aparca el PR y no mergea" {
  mkpr 19 "scripts/g.sh"; review 19 APPROVE correctness; echo fail > "$FAKE/19.checks"
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
  grep -q '"reason":"ci_roja"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "fail: main roja tras el merge para el sprint sin seguir" {
  mkpr 20 "scripts/h.sh"; mkpr 21 "scripts/i.sh"
  review 20 APPROVE correctness; review 21 APPROVE correctness; echo fail > "$FAKE/main_ci"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$(paste -sd, "$FAKE/merged")" = "20" ]
  [[ "$output" == *"STOP"* ]]
}

@test "block: STOP manual impide cualquier merge" {
  mkpr 22 "scripts/j.sh"; review 22 APPROVE correctness
  plan_and_grant
  bash "$SCRIPT" stop
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
}

@test "block: head cambiado tras la revisión aparca el PR" {
  mkpr 23 "scripts/k.sh"; review 23 APPROVE correctness
  plan_and_grant
  printf '%040d' 9 > "$FAKE/23.head"
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
}

@test "invalid: manifiesto alterado tras el grant aborta el run" {
  mkpr 24 "scripts/l.sh"; review 24 APPROVE correctness
  plan_and_grant
  echo '{"prs":[]}' > "$MERGE_SPRINT_HOME/manifest.json"
  run bash "$SCRIPT" run
  [ "$status" -eq 4 ]
}

@test "invalid: grant con digest distinto del manifiesto se rechaza" {
  mkpr 25 "scripts/m.sh"; review 25 APPROVE correctness
  bash "$SCRIPT" plan
  run bash "$SCRIPT" grant 0000
  [ "$status" -eq 3 ]
}

@test "invalid: ledger manipulado se detecta y el run aborta" {
  mkpr 26 "scripts/n.sh"; review 26 APPROVE correctness
  plan_and_grant
  sed -i '1s/GRANT/XXXXX/' "$MERGE_SPRINT_HOME/ledger.jsonl"
  echo '{"event":"x","prev":"bad"}' >> "$MERGE_SPRINT_HOME/ledger.jsonl"
  run bash "$SCRIPT" run
  [ "$status" -eq 4 ]
}

@test "boundary: max_merges=1 mergea solo uno" {
  sed -i 's/max_merges=40/max_merges=1/' "$MERGE_SPRINT_POLICY"
  mkpr 27 "scripts/o.sh"; mkpr 28 "scripts/p.sh"
  review 27 APPROVE correctness; review 28 APPROVE correctness
  plan_and_grant
  bash "$SCRIPT" run
  [ "$(wc -l < "$FAKE/merged")" -eq 1 ]
}

@test "error: política ausente falla cerrado" {
  rm -f "$MERGE_SPRINT_POLICY"
  run bash "$SCRIPT" plan
  [ "$status" -eq 2 ]
}

@test "empty: sin grant el run no mergea nada" {
  mkpr 29 "scripts/q.sh"; review 29 APPROVE correctness
  run bash "$SCRIPT" run
  [ "$status" -eq 3 ]
  [ ! -e "$FAKE/merged" ]
}

@test "error: revisión modificada tras registrarla invalida el PR" {
  mkpr 30 "scripts/r.sh"; review 30 APPROVE correctness
  for f in "$MERGE_SPRINT_HOME"/reviews/30-*; do echo "x" >> "$f"; done
  run bash "$SCRIPT" plan
  [[ "$output" != *"#30"* ]]
}

# ── v2: re-sync autónomo con main (repo git temporal con remoto bare; nunca GitHub) ──
v2_repo() { export MERGE_SPRINT_RESYNC=1; }
v2_pr() {  # v2_pr <n> <fichero> <contenido> : rama pr-<n> con un commit; registra la revisión sobre su head
  G switch -q -c "pr-$1" main; mkdir -p "$(dirname "$MERGE_SPRINT_GIT_ROOT/$2")"; echo "$3" > "$MERGE_SPRINT_GIT_ROOT/$2"; G add "$2"; G commit -qm "pr $1"; G push -q origin "pr-$1"; G switch -q main
  echo "pr-$1" > "$FAKE/$1.branch"; echo x > "$FAKE/$1.head"; echo "scripts/x$1.sh" > "$FAKE/$1.files"
  local s; s=$(git --git-dir="$BARE" rev-parse "refs/heads/pr-$1")
  echo "VERDICT: APPROVE pr=$1 sha=$s role=correctness tier=2 reviewer=rev-agent author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$TMPDIR_T/r$1.md"
  rr_codex "$1" "$TMPDIR_T/r$1.md"
}
main_moves() {  # main_moves <fichero> <contenido>
  echo "$2" > "$MERGE_SPRINT_GIT_ROOT/$1"; G add "$1"; G commit -qm "main $1"; G push -q origin main
}

@test "v2 positivo: PR desfasado sin conflicto se re-sincroniza, se empuja y se mergea" {
  v2_repo; v2_pr 40 b.txt pr40
  main_moves c.txt main1
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 40 "$FAKE/merged"
  git --git-dir="$BARE" merge-base --is-ancestor refs/heads/main refs/heads/pr-40
  grep -q '"event":"RESYNC"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "v2 conflict: conflicto real fuera de derivados aparca el PR sin mergear ni empujar" {
  v2_repo; v2_pr 41 a.txt pr41
  main_moves a.txt main-cambia-a
  local before; before=$(git --git-dir="$BARE" rev-parse refs/heads/pr-41)
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"conflicto_real"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$(git --git-dir="$BARE" rev-parse refs/heads/pr-41)" = "$before" ]
}

@test "v2 block: commit de código posterior a la revisión en un path de tier 3 para el sprint (prefiltro del juez)" {
  v2_repo; v2_pr 42 d.txt pr42
  plan_and_grant
  G switch -q pr-42; echo cambio-colado >> "$MERGE_SPRINT_GIT_ROOT/d.txt"; G commit -qam sneaky; G push -q origin pr-42; G switch -q main
  main_moves e.txt main2
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tier"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "boundary: 12 registros concurrentes dejan la cadena íntegra (cerrojo en chain_append)" {
  local n
  for n in $(seq 50 61); do mkpr "$n" "scripts/c$n.sh"; done
  for n in $(seq 50 61); do review "$n" APPROVE correctness >/dev/null & done
  wait
  [ "$(wc -l < "$MERGE_SPRINT_HOME/reviews.jsonl")" -eq 12 ]
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 0 ]
}

@test "v3 positivo: main avanza tras el resync, el merge se rechaza por desfase y al reintentar se mergea" {
  v2_repo; v2_pr 50 f.txt pr50
  echo 1 > "$FAKE/50.reject"; echo DIRTY > "$FAKE/50.mss"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 50 "$FAKE/merged"
  grep -q '"event":"RETRY"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "v3 boundary: desfase persistente agota MERGE_SPRINT_TRIES y aparca sin mergear" {
  v2_repo; v2_pr 51 g.txt pr51
  echo 9 > "$FAKE/51.reject"; echo BEHIND > "$FAKE/51.mss"
  export MERGE_SPRINT_TRIES=2
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  [ "$(grep -c '"event":"RETRY"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 2 ]
  grep -q '"reason":"main_movido_sin_converger"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "v3 block: merge rechazado sin desfase (CLEAN) aparca como merge_rechazado sin reintentar" {
  v2_repo; v2_pr 52 h.txt pr52
  echo 1 > "$FAKE/52.reject"
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  ! grep -q '"event":"RETRY"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  grep -q '"reason":"merge_rechazado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

# SE-501 AC-13 (sustituye a «v3 positivo: conflicto solo en el índice de reglas se trata como derivado»):
# D ya no es un derivado regenerable. Una PR que lo cambió antes del corte choca modify/delete con main;
# resync lo saca del índice (como derived.sh drop), sin generadores, y la PR se mergea sin D.
@test "SE-501 AC-13 positivo: PR que cambió el índice de reglas antes del corte; resync lo saca del diff y se mergea" {
  v2_repo; mkdir -p "$MERGE_SPRINT_GIT_ROOT/docs/rules"
  main_moves docs/rules/INDEX.md base-index
  v2_pr 53 docs/rules/INDEX.md index-pr53
  G rm -q docs/rules/INDEX.md; G commit -qm "corte SE-501"; G push -q origin main
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 53 "$FAKE/merged"
  ! grep -q '"reason":"conflicto_real"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  run git --git-dir="$BARE" cat-file -e refs/heads/pr-53:docs/rules/INDEX.md
  [ "$status" -ne 0 ]
}

# AC-13 sobre la equivalencia de heads (plan): H0 revisado, H1 = H0 + un commit posterior.
d_pr() {  # d_pr <n> : PR revisada que añade x<n>.txt y una ruta de D (.scm/registry.json); deja la rama activa
  G switch -q -c "pr-$1" main; mkdir -p "$MERGE_SPRINT_GIT_ROOT/.scm"
  echo "pr$1" > "$MERGE_SPRINT_GIT_ROOT/x$1.txt"; echo reg > "$MERGE_SPRINT_GIT_ROOT/.scm/registry.json"
  G add -A; G commit -qm "pr $1 con D"; G push -q origin "pr-$1"
  echo "pr-$1" > "$FAKE/$1.branch"; echo x > "$FAKE/$1.head"; echo "scripts/x$1.sh" > "$FAKE/$1.files"
  local s; s=$(git --git-dir="$BARE" rev-parse "refs/heads/pr-$1")
  echo "VERDICT: APPROVE pr=$1 sha=$s role=correctness tier=2 reviewer=rev-agent author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$TMPDIR_T/r$1.md"
  rr_codex "$1" "$TMPDIR_T/r$1.md"
}
d_push() { G commit -qm "$1"; G push -q origin "HEAD:$(G branch --show-current)"; G switch -q main; }

@test "SE-501 AC-13 positivo: H1 = T + commit de derived.sh drop que solo borra D es equivalente" {
  v2_repo; d_pr 55
  G rm -q --cached .scm/registry.json; d_push "chore(derived): drop"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"#55(t2)"* ]]
}

@test "SE-501 AC-13 block: el commit de drop que además borra otra ruta no es equivalente" {
  v2_repo; d_pr 56
  G rm -q --cached .scm/registry.json x56.txt; d_push "drop de más"
  run bash "$SCRIPT" plan
  [[ "$output" != *"#56(t2)"* ]]
  [[ "$output" == *"excluida PR 56: la cabeza actual no es equivalente"* ]]
}

@test "SE-501 AC-13 block: H1 que modifica una ruta de D respecto a T no es equivalente" {
  v2_repo; d_pr 57
  echo reg-otro > "$MERGE_SPRINT_GIT_ROOT/.scm/registry.json"; G add -A; d_push "D cambiado"
  run bash "$SCRIPT" plan
  [[ "$output" != *"#57(t2)"* ]]
  [[ "$output" == *"excluida PR 57: la cabeza actual no es equivalente"* ]]
}

pr_absorbs_main() {  # pr_absorbs_main <n> : el workflow remoto integra main en la rama del PR (merge, sin código propio)
  G switch -q "pr-$1"; G merge -q --no-edit main; G push -q origin "pr-$1"; G switch -q main
}

@test "v3 positivo: plan admite el PR si el head solo absorbió main tras la revisión (manifiesto con el sha revisado)" {
  enable_delegation
  v2_repo; v2_pr 60 i.txt pr60
  local reviewed; reviewed=$(git --git-dir="$BARE" rev-parse refs/heads/pr-60)
  main_moves j.txt main60; pr_absorbs_main 60
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"#60"* ]]
  grep -q "\"head\":\"$reviewed\"" "$MERGE_SPRINT_HOME/manifest.json"
}

@test "delegación apagada: digest vacío trata el recibo como inexistente y deja emitir grant por lote" {
  write_delegation_fixture
  v2_repo; v2_pr 62 a.txt pr62
  review 62 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  run python3 -c 'import json,sys; assert "delegation" not in json.load(open(sys.argv[1]))' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
  local digest; digest=$(sha256sum "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)
  run bash "$SCRIPT" grant "$digest"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 62 "$FAKE/merged"
  run python3 -c 'import json,sys; rows=list(map(json.loads,open(sys.argv[1]))); assert not any("delegation_receipt" in r for r in rows)' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$status" -eq 0 ]
}

@test "digest fijado rechaza una política SE-488 alterada byte a byte" {
  enable_delegation
  printf '\n' >> "$MERGE_SPRINT_FIXED_APPROVAL"
  v2_repo; v2_pr 63 b.txt pr63
  review 63 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
  [[ "$output" == *"digest de política SE-488 distinto del fijado"* ]]
}

@test "digest fijado y política ausente falla cerrado" {
  enable_delegation
  rm -f "$MERGE_SPRINT_FIXED_APPROVAL"
  v2_repo; v2_pr 64 c.txt pr64
  review 64 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 3 ]
  [[ "$output" == *"digest de delegación fijado pero falta la política SE-488"* ]]
}

@test "v3 block: plan excluye el PR si tras la revisión entró código propio aunque también absorbiera main" {
  enable_delegation
  v2_repo; v2_pr 61 k.txt pr61
  G switch -q pr-61; echo colado >> "$MERGE_SPRINT_GIT_ROOT/k.txt"; G commit -qam sneaky; G push -q origin pr-61; G switch -q main
  main_moves l.txt main61; pr_absorbs_main 61
  run bash "$SCRIPT" plan
  [[ "$output" != *"#61"* ]]
}

fake_scanner() {  # fake_scanner <salida> <exit> : escáner y firmador falsos en main del repo temporal
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  printf '#!/usr/bin/env bash\necho "%s"; exit %s\n' "$1" "$2" > "$MERGE_SPRINT_GIT_ROOT/scripts/confidentiality-scan.sh"
  printf '#!/usr/bin/env bash\ndate +%%s%%N > .confidentiality-signature\n' > "$MERGE_SPRINT_GIT_ROOT/scripts/confidentiality-sign.sh"
  G add scripts; G commit -qm "escáner falso"; G push -q origin main
}

@test "v3 positivo: escáner CLEAN sin avisos (exit 0) cuenta como aprobado y el PR se mergea" {
  v2_repo; fake_scanner "CLEAN — no violations" 0
  v2_pr 70 m.txt pr70
  main_moves n.txt main70
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 70 "$FAKE/merged"
  ! grep -q '"reason":"confidencialidad"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
}

@test "v3 block: escáner con violaciones (exit 1) aparca por confidencialidad aunque imprima PASSED" {
  v2_repo; fake_scanner "BLOCKED — PASSED es parte del texto" 1
  v2_pr 71 o.txt pr71
  main_moves p.txt main71
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"confidencialidad"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

fake_sam() {  # SAM falso que, como el real, registra el último commit de .scm/registry.json
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  cat > "$MERGE_SPRINT_GIT_ROOT/scripts/generate-capability-map.py" <<'PY'
import os
# Determinista, como el real (SE-500: .scm/ se compara byte a byte con su regeneración); cambia con el árbol.
os.makedirs(".scm", exist_ok=True)
open(".scm/registry.json", "w").write(" ".join(sorted(f for f in os.listdir(".") if not f.startswith("."))))
PY
  cat > "$MERGE_SPRINT_GIT_ROOT/scripts/sam.py" <<'PY'
import os, subprocess, sys
cur = subprocess.run(["git", "log", "-1", "--format=%H", "--", ".scm/registry.json"], capture_output=True, text=True).stdout.strip()
if sys.argv[1] == "generate":
    os.makedirs(".scm", exist_ok=True); open(".scm/sam.json", "w").write(cur)
else:
    print("SAM: FRESH" if os.path.exists(".scm/sam.json") and open(".scm/sam.json").read() == cur else "SAM: STALE")
PY
  G add scripts; G commit -qm "SAM falso"; G push -q origin main
}

# SE-501 AC-13 (sustituye a «v3 positivo: el resync deja el SAM FRESH»): resync no ejecuta generadores de D
# ni firma. Con mapa, SAM y firmador espía en main, la rama re-sincronizada queda sin .scm/ ni firma.
@test "SE-501 AC-13: resync no ejecuta generadores de D ni firma (mapa, SAM y firmador espía sin rastro)" {
  v2_repo; fake_sam; fake_scanner "CLEAN" 0
  v2_pr 80 q.txt pr80
  main_moves r.txt main80
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 80 "$FAKE/merged"
  grep -q '"event":"RESYNC"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  local t="$TMPDIR_T/chk"; git clone -q -b pr-80 "$BARE" "$t"
  [ ! -e "$t/.scm" ]
  [ ! -e "$t/.confidentiality-signature" ]
}

# ── v4: anomalías del run, vuelta a Draft, etiqueta de auto-rebase y reservas F5 ──

@test "AC-16 error: plan sin checks obligatorios en la protección de main falla cerrado" {
  mkpr 90 "scripts/s.sh"; review 90 APPROVE correctness; : > "$FAKE/required"
  run bash "$SCRIPT" plan
  [ "$status" -eq 4 ]
  [ ! -e "$MERGE_SPRINT_HOME/manifest.json" ]
}

@test "AC-16 block: checks obligatorios vivos reducidos o vacíos paran el sprint sin merge" {
  printf 'CI\nsecurity\n' > "$FAKE/required"
  mkpr 91 "scripts/t.sh"; review 91 APPROVE correctness
  plan_and_grant
  grep -q '"required_checks":\["CI","security"\]' "$MERGE_SPRINT_HOME/manifest.json"
  echo CI > "$FAKE/required"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"checks_obligatorios_reducidos"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  : > "$FAKE/required"; regrant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"checks_obligatorios_vacios"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-17 block: ejecutor distinto del blob del manifiesto para el sprint" {
  echo "# otra versión" >> "$MERGE_SPRINT_GIT_ROOT/scripts/merge-sprint.sh"; G commit -qam "ejecutor cambiado"; G push -q origin main
  mkpr 92 "scripts/u.sh"; review 92 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"blob_ejecutor"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-17 block: clasificador distinto del blob del manifiesto para el sprint" {
  echo "# otra versión" >> "$MERGE_SPRINT_GIT_ROOT/scripts/risk-tier.py"; G commit -qam "clasificador cambiado"; G push -q origin main
  mkpr 93 "scripts/v.sh"; review 93 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"blob_clasificador"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-17 block: revoke entre dos merges impide el siguiente" {
  mkpr 94 "scripts/w.sh"; mkpr 95 "scripts/x.sh"
  review 94 APPROVE correctness; review 95 APPROVE correctness
  echo "bash '$SCRIPT' revoke" > "$FAKE/94.on_merge"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]   # spec §2.5 y AC: grant revocado es anomalía, exit ≠ 0
  [ "$(paste -sd, "$FAKE/merged")" = "94" ]
  grep -q '"reason":"grant_revocado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-18 block: PR reapuntado a otra base para el sprint por anomalía" {
  mkpr 96 "scripts/y.sh"; review 96 APPROVE correctness
  plan_and_grant
  echo develop > "$FAKE/96.base"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"pr_alterado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-18 block: PR con otro repo de head o cerrado y reabierto para el sprint" {
  mkpr 97 "scripts/z.sh"; review 97 APPROVE correctness
  plan_and_grant
  echo fork/repo > "$FAKE/97.repo"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  mv "$FAKE/97.repo" "$TMPDIR_T/97.repo.old"; echo 1 > "$FAKE/97.reopens"; regrant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/merged" ]
  [ "$(grep -c '"reason":"pr_alterado"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 2 ]
}

@test "AC-22 positivo: PR aparcado tras gh pr ready vuelve a Draft; sin ready no se toca" {
  mkpr 98 "scripts/aa.sh"; review 98 APPROVE correctness; echo 1 > "$FAKE/98.reject"
  mkpr 99 "scripts/ab.sh"; review 99 APPROVE correctness; echo fail > "$FAKE/99.checks"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -q '"reason":"merge_rechazado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -qx 'pr ready 98 -R .* --undo' "$FAKE/calls"
  ! grep -q 'pr ready 99' "$FAKE/calls" || false
}

@test "AC-23 positivo: se etiquetan los PRs del manifiesto antes del primer merge y al terminar se retira la etiqueta de los no mergeados" {
  mkpr 100 "scripts/ac.sh"; review 100 APPROVE correctness
  mkpr 101 "scripts/ad.sh"; review 101 APPROVE correctness; echo fail > "$FAKE/101.checks"
  plan_and_grant
  local id; id=$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -c1-12)
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -q "api -X POST repos/.*/issues/100/labels -f labels\[\]=merge-sprint:$id" "$FAKE/calls"
  grep -q "api -X POST repos/.*/issues/101/labels -f labels\[\]=merge-sprint:$id" "$FAKE/calls"
  [ "$(grep -n -- "/labels -f labels" "$FAKE/calls" | tail -1 | cut -d: -f1)" -lt "$(grep -n '^pr merge' "$FAKE/calls" | head -1 | cut -d: -f1)" ]
  grep -q "api -X DELETE repos/.*/issues/101/labels/merge-sprint:$id" "$FAKE/calls"
  ! grep -q "api -X DELETE repos/.*/issues/100/labels" "$FAKE/calls" || false
}

auto_rebase_list_step() {  # ejecuta el paso «List open PRs» del workflow real con un gh simulado
  python3 -c 'import sys,yaml
w=yaml.safe_load(open(".github/workflows/auto-rebase-open-prs.yml"))
print(next(s["run"] for s in w["jobs"]["rebase"]["steps"] if s.get("name")=="List open PRs"))' > "$TMPDIR_T/step.sh"
  mkdir -p "$TMPDIR_T/wf"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$TMPDIR_T/prs.json" > "$TMPDIR_T/wf/gh"; chmod +x "$TMPDIR_T/wf/gh"
  : > "$TMPDIR_T/gh_output"
  PATH="$TMPDIR_T/wf:$PATH" GITHUB_OUTPUT="$TMPDIR_T/gh_output" bash "$TMPDIR_T/step.sh"
}

@test "AC-23 positivo: el workflow de auto-rebase omite los PRs con etiqueta merge-sprint:<id>" {
  cat > "$TMPDIR_T/prs.json" <<'JSON'
[{"number":7,"headRefName":"a","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","labels":[{"name":"merge-sprint:abc123abc123"}]},
 {"number":8,"headRefName":"b","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","labels":[{"name":"bug"}]},
 {"number":9,"headRefName":"c","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","labels":[]}]
JSON
  run auto_rebase_list_step
  [ "$status" -eq 0 ]
  local prs; prs=$(sed -n '/^prs<<EOF$/,/^EOF$/p' "$TMPDIR_T/gh_output" | sed '1d;$d')
  [ "$(jq -c '[.[].number]' <<<"$prs")" = "[8,9]" ]
}

@test "AC-25 boundary: dos run concurrentes, el segundo termina con error sin tocar nada" {
  mkpr 102 "scripts/ae.sh"; review 102 APPROVE correctness
  plan_and_grant
  exec 7>"$MERGE_SPRINT_HOME/run.lock"; flock -n 7
  run bash "$SCRIPT" run
  exec 7>&-
  [ "$status" -eq 3 ]
  [[ "$output" == *"otro sprint en curso"* ]]
  [ ! -e "$FAKE/merged" ]
}

@test "AC-25 positivo: proceso muerto entre el merge y el ledger; el siguiente run reconcilia con la reserva F5" {
  mkpr 103 "scripts/af.sh"; mkpr 104 "scripts/ag.sh"
  review 103 APPROVE correctness; review 104 APPROVE correctness
  echo 'kill -9 $GHPPID' > "$FAKE/103.on_merge"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  ! grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  mv "$FAKE/103.on_merge" "$TMPDIR_T/103.on_merge.old"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep '"pr":"103"' | grep -q '"equivalence":"reconciled"'
  ! grep -q '"reason":"merge_externo"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  [ "$(paste -sd, "$FAKE/merged")" = "103,104" ]
  [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["merged"])' "$MERGE_SPRINT_HOME/grant.json")" -eq 2 ]
}

@test "AC-26 block: PR del manifiesto mergeado sin reserva de este grant para el sprint por anomalía" {
  mkpr 105 "scripts/ah.sh"; mkpr 106 "scripts/ai.sh"
  review 105 APPROVE correctness; review 106 APPROVE correctness
  plan_and_grant
  echo MERGED > "$FAKE/105.state"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"merge_externo"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-20 block: fichero STOP creado entre los checks y el merge impide el merge" {
  mkpr 107 "scripts/aj.sh"; review 107 APPROVE correctness
  plan_and_grant
  # el gh falso crea el STOP justo al responder la consulta de checks
  echo "touch '$MERGE_SPRINT_HOME/STOP'" > "$FAKE/checks_hook"
  sed -i 's|"pr checks") printf|"pr checks") [[ -f "$F/checks_hook" ]] \&\& bash "$F/checks_hook"; printf|' "$GH"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"stop_antes_de_merge"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

# ── v5: juez de cambios posteriores al grant (§2.7) ──
jpr() {  # jpr <n> <fichero> <contenido> : PR v2 cuyo diff declarado es el fichero real
  v2_repo; v2_pr "$1" "$2" "$3"; echo "$2" > "$FAKE/$1.files"
}
fix_commit() {  # fix_commit <n> <orden> : commit del agente «fixer» en la rama del PR
  G switch -q "pr-$1"; (cd "$MERGE_SPRINT_GIT_ROOT" && eval "$2")
  G add -A; git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=f@f -c user.name=fixer -c commit.gpgsign=false commit -qm fix
  G push -q origin "pr-$1"; G switch -q main
}
no_request() { ! compgen -G "$MERGE_SPRINT_HOME/judge/*/*.request.json" >/dev/null; }

@test "AC-11 block: delta que toca un fichero fuera de files para sin solicitar al juez" {
  v2_repo; main_moves scripts/otro.sh base
  jpr 110 scripts/d.sh l1; plan_and_grant
  fix_commit 110 'echo otro >> scripts/otro.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_fuera_de_files"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request; [ ! -e "$FAKE/merged" ]
}

@test "AC-11 block: delta que toca un path de gobernanza para sin solicitar al juez" {
  jpr 111 scripts/d.sh l1; plan_and_grant
  fix_commit 111 'echo "# x" >> scripts/risk-tier.py'
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tier"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-11 block: delta que añade un fichero para sin solicitar al juez" {
  jpr 112 scripts/d.sh l1; plan_and_grant
  fix_commit 112 'echo nuevo > scripts/nuevo.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_alta_baja"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-11 block: delta que elimina un @test para sin solicitar al juez" {
  jpr 113 tests/t.bats $'@test "a" {\n  [ 1 -eq 1 ]\n}\n@test "b" {\n  true\n}'
  plan_and_grant
  fix_commit 113 "sed -i '4,6d' tests/t.bats"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tests_eliminados"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-11 boundary: delta de más de 200 líneas para; uno de 200 se solicita al juez" {
  jpr 114 scripts/d.sh l1; plan_and_grant
  fix_commit 114 'seq 1 201 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tamano"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-11 boundary: delta de 200 líneas en un fichero del PR pasa el prefiltro y queda awaiting_judge" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 115 scripts/d.sh l1; plan_and_grant
  fix_commit 115 'seq 1 200 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  ls "$MERGE_SPRINT_HOME"/judge/*/115-*.request.json
  grep -q '"event":"JUDGE_REQUEST"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

judge_setup() {  # judge_setup <n> : PR con commit de arreglo tras el grant, solicitud emitida y sprint en pausa
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr "$1" scripts/d.sh l1; plan_and_grant
  H0=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["prs"][0]["head"])' "$MERGE_SPRINT_HOME/manifest.json")
  fix_commit "$1" 'echo l2 >> scripts/d.sh'
  H1=$(git --git-dir="$BARE" rev-parse "refs/heads/pr-$1")
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  grep -q '"event":"PAUSE"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}
verdict() {  # verdict <n> <línea> : registra un veredicto del juez
  local f; f=$(mktemp "$TMPDIR_T/v.XXXX"); echo "$2" > "$f"
  rr_codex "$1" "$f"
}
safe_line() { echo "JUDGE: SAFE pr=$1 from=$H0 to=$H1 judge=${2:-judge-agent} fix_author=f@f scope=unchanged security=unchanged reason=${3:-implementa_p2}"; }

@test "AC-12 positivo: SAFE válido → CI nueva sobre to y merge con --match-head-commit to; manifiesto y grant intactos" {
  judge_setup 120
  local mbefore; mbefore=$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json")
  local gbefore; gbefore=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d.pop("merged"); print(json.dumps(d,sort_keys=True))' "$MERGE_SPRINT_HOME/grant.json")
  verdict 120 "$(safe_line 120)"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 120 "$FAKE/merged"
  grep -q "pr merge 120 .*--match-head-commit $H1" "$FAKE/calls"
  grep '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep -q '"equivalence":"judge_safe"'
  [ "$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json")" = "$mbefore" ]
  [ "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d.pop("merged"); print(json.dumps(d,sort_keys=True))' "$MERGE_SPRINT_HOME/grant.json")" = "$gbefore" ]
}

@test "AC-12 block: veredicto STOP del juez para el sprint" {
  judge_setup 121
  verdict 121 "JUDGE: STOP pr=121 from=$H0 to=$H1 judge=judge-agent fix_author=f@f scope=changed security=unchanged reason=amplia"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_stop"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 block: SAFE con scope=changed cuenta como STOP" {
  judge_setup 122
  verdict 122 "JUDGE: SAFE pr=122 from=$H0 to=$H1 judge=judge-agent fix_author=f@f scope=changed security=unchanged reason=x"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_stop"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-12 invalid: veredicto con formato inválido para el sprint" {
  judge_setup 123
  verdict 123 "JUDGE: SAFE pr=123 from=$H0 to=$H1 judge=judge-agent"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_formato"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 invalid: from o to erróneos paran el sprint" {
  judge_setup 124
  local h0=$H0; H0=$(printf '%040d' 1)
  verdict 124 "$(safe_line 124)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_from_to"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 block: judge igual al email git del autor del arreglo para el sprint (id ≠ email: límite declarado)" {
  judge_setup 125
  verdict 125 "$(safe_line 125 f@f)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_no_independiente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-12 block: judge igual al autor original o al orquestador para el sprint" {
  judge_setup 126
  verdict 126 "$(safe_line 126 impl-agent)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_no_independiente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "AC-12 block: dos veredictos para el mismo (pr, to) paran el sprint" {
  judge_setup 127
  verdict 127 "$(safe_line 127 judge-a r1)"; verdict 127 "$(safe_line 127 judge-b r2)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_duplicado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 block: plazo del juez vencido sin veredicto para el sprint" {
  export MERGE_SPRINT_JUDGE_MIN=0 MERGE_SPRINT_JUDGE_POLLS=1
  jpr 128 scripts/d.sh l1; plan_and_grant
  fix_commit 128 'echo l2 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_plazo"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 error: veredicto alterado tras registrarlo para el sprint" {
  judge_setup 129
  verdict 129 "$(safe_line 129)"
  for f in "$MERGE_SPRINT_HOME"/judge/129-*.verdict.md; do echo x >> "$f"; done
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_alterado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

# ── v6: correcciones de la revisión independiente de la PR #1375 ──

@test "AC-26 block: merge rechazado y luego mergeado fuera del sprint no se reconcilia como propio" {
  mkpr 140 "scripts/ba.sh"; review 140 APPROVE correctness; echo 1 > "$FAKE/140.reject"
  plan_and_grant
  run bash "$SCRIPT" run
  grep -q '"reason":"merge_rechazado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  echo MERGED > "$FAKE/140.state"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"merge_externo"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  ! grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
}

@test "AC-26 block: reserva submitted con merge real de otro head o de otra cuenta para por merge_externo" {
  mkpr 141 "scripts/bb.sh"; review 141 APPROVE correctness
  echo 'kill -9 $GHPPID' > "$FAKE/141.on_merge"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  mv "$FAKE/141.on_merge" "$TMPDIR_T/141.on_merge.old"
  printf '%040d' 7 > "$FAKE/141.head"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  sha_of 141 > "$FAKE/141.head"; echo otra-cuenta > "$FAKE/141.merged_by"; regrant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ "$(grep -c '"reason":"merge_externo"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 2 ]
  ! grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
}

@test "§2.7 boundary: commit nuevo tras una solicitud al juez la deja obsoleta y se solicita el head nuevo" {
  judge_setup 142
  fix_commit 142 'echo l3 >> scripts/d.sh'
  local h2; h2=$(git --git-dir="$BARE" rev-parse refs/heads/pr-142)
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  [ -n "$(find "$MERGE_SPRINT_HOME/judge" -name "142-$h2.request.json")" ]
}

@test "§2.7 boundary: una solicitud caducada de un grant anterior no bloquea el grant nuevo del mismo manifiesto" {
  judge_setup 143
  local f; f=$(find "$MERGE_SPRINT_HOME/judge" -name '143-*.request.json')
  python3 -c 'import json,sys; q=json.load(open(sys.argv[1])); q["requested_epoch"]-=7200; json.dump(q,open(sys.argv[1],"w"))' "$f"
  run bash "$SCRIPT" grant "$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)"
  [ "$status" -eq 0 ]
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  ! grep -q '"reason":"judge_plazo"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  [ "$(find "$MERGE_SPRINT_HOME/judge" -name '143-*.request.json' | wc -l)" -eq 2 ]
}

@test "D6 positivo: en pausa awaiting_judge el PR conserva la etiqueta; un STOP del juez la retira" {
  judge_setup 144
  grep -q "api -X POST repos/.*/issues/144/labels -f labels\[\]=merge-sprint:" "$FAKE/calls"
  ! grep -q "api -X DELETE repos/.*/issues/144/labels" "$FAKE/calls" || false
  verdict 144 "JUDGE: STOP pr=144 from=$H0 to=$H1 judge=judge-agent fix_author=f@f scope=changed security=unchanged reason=amplia"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q "api -X DELETE repos/.*/issues/144/labels/merge-sprint:" "$FAKE/calls"
}

@test "AC-22 boundary: PR que ya no era Draft no se toca con ready ni vuelve a Draft al aparcarse" {
  mkpr 145 "scripts/bc.sh"; review 145 APPROVE correctness; echo 1 > "$FAKE/145.reject"; echo false > "$FAKE/145.draft"
  plan_and_grant
  run bash "$SCRIPT" run
  grep -q '"reason":"merge_rechazado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  ! grep -q 'pr ready 145' "$FAKE/calls" || false
}

@test "§2.7 boundary: un derivado grande en el delta no rompe la solicitud al juez ni viaja en su diff" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 146 scripts/d.sh l1; plan_and_grant
  # SE-501: .scm/ ya no es derivado; el derivado grande que queda es la hoja de ruta de propuestas.
  fix_commit 146 'mkdir -p docs/propuestas && python3 -c "print(\"x\"*300000)" > docs/propuestas/ROADMAP-CURRENT.md && echo l2 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  local f; f=$(find "$MERGE_SPRINT_HOME/judge" -name '146-*.request.json')
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1]))["diff"]; assert "scripts/d.sh" in d and "ROADMAP-CURRENT" not in d' "$f"
}

@test "SE-501 §2.7 block: una ruta de D añadida tras el grant no se oculta al juez: el prefiltro para el sprint" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 147 scripts/d.sh l1; plan_and_grant
  fix_commit 147 'mkdir -p .scm && echo x > .scm/registry.json && echo l2 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  [[ "$output" == *"judge_prefiltro_alta_baja #147"* ]]
}

@test "AC-11 block: borrar una línea cuyo contenido empieza por «--assert» cuenta como aserción eliminada" {
  jpr 147 tests/t.sh $'echo a\n--assert x\necho b'
  plan_and_grant
  fix_commit 147 "sed -i '2d' tests/t.sh"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tests_eliminados"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-11 block: añadir skip a un test lo debilita y para sin solicitar al juez" {
  jpr 148 tests/t.bats $'@test "a" {\n  [ 1 -eq 1 ]\n}'
  plan_and_grant
  fix_commit 148 "sed -i '2i\\  skip \"luego\"' tests/t.bats"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tests_debilitados"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "AC-12 block: judge igual al orquestador (savia-orquestadora) para el sprint" {
  judge_setup 149
  verdict 149 "$(safe_line 149 savia-orquestadora)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_no_independiente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "AC-12 block: fix_author del veredicto distinto del autor real del arreglo para el sprint" {
  judge_setup 150
  verdict 150 "JUDGE: SAFE pr=150 from=$H0 to=$H1 judge=judge-agent fix_author=otro@x scope=unchanged security=unchanged reason=x"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_fix_author"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "MERGE_SPRINT_JUDGE_MIN cambiado tras plan aborta el run" {
  judge_setup 151
  export MERGE_SPRINT_JUDGE_MIN=0
  verdict 151 "$(safe_line 151)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_min_distinto"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "D6 positivo: plan borra etiquetas merge-sprint huérfanas, nunca la del grant vigente ni otras; con un run en curso no toca nada" {
  mkpr 152 "scripts/bd.sh"; review 152 APPROVE correctness
  plan_and_grant
  local id; id=$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -c1-12)
  printf 'merge-sprint:aaaaaaaaaaaa\nmerge-sprint:%s\nbug\n' "$id" > "$FAKE/labels"
  exec 7>"$MERGE_SPRINT_HOME/run.lock"; flock -n 7
  run bash "$SCRIPT" plan
  exec 7>&-
  ! grep -q '^label delete' "$FAKE/calls" || false
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  grep -q '^label delete merge-sprint:aaaaaaaaaaaa ' "$FAKE/calls"
  ! grep -q "^label delete merge-sprint:$id" "$FAKE/calls" || false
  ! grep -q '^label delete bug' "$FAKE/calls" || false
}

# ── v7: segunda revisión independiente de la PR #1375 ──

@test "AC-18 block: base cambiada mientras se espera al juez para el sprint antes del merge de la cola" {
  judge_setup 160
  verdict 160 "$(safe_line 160)"
  # el gh falso reapunta la base al responder la consulta de checks de la cola (después del bucle principal)
  echo "echo develop > '$FAKE/160.base'" > "$FAKE/checks_hook"
  sed -i 's|"pr checks") printf|"pr checks") [[ -f "$F/checks_hook" ]] \&\& bash "$F/checks_hook"; printf|' "$GH"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"pr_alterado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
  ! grep -q '^pr merge 160' "$FAKE/calls" || false
}

@test "AC-18 positivo: sin cambios de metadatos durante la espera de CI el merge sigue adelante" {
  mkpr 161 "scripts/ca.sh"; review 161 APPROVE correctness
  plan_and_grant
  echo "true" > "$FAKE/checks_hook"
  sed -i 's|"pr checks") printf|"pr checks") [[ -f "$F/checks_hook" ]] \&\& bash "$F/checks_hook"; printf|' "$GH"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 161 "$FAKE/merged"
}

@test "AC-18 block: repo de head cambiado durante la espera de CI del bucle principal para el sprint" {
  mkpr 162 "scripts/cb.sh"; review 162 APPROVE correctness
  plan_and_grant
  echo "echo fork/otro > '$FAKE/162.repo'" > "$FAKE/checks_hook"
  sed -i 's|"pr checks") printf|"pr checks") [[ -f "$F/checks_hook" ]] \&\& bash "$F/checks_hook"; printf|' "$GH"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"pr_alterado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "boundary: revoke espera al cerrojo del contador y no se pierde ni se recrea el grant" {
  mkpr 163 "scripts/cc.sh"; review 163 APPROVE correctness
  plan_and_grant
  exec 7>"$MERGE_SPRINT_HOME/grant.json.lock"; flock -n 7
  run timeout 2 bash "$SCRIPT" revoke
  exec 7>&-
  [ "$status" -eq 124 ]
  [ -f "$MERGE_SPRINT_HOME/grant.json" ]
  run bash "$SCRIPT" revoke
  [ "$status" -eq 0 ]
  [ ! -f "$MERGE_SPRINT_HOME/grant.json" ]
}

@test "boundary: plan omite un PR con fork borrado (repo de head «/») sin vaciar el manifiesto" {
  mkpr 164 "scripts/cd.sh"; review 164 APPROVE correctness; echo / > "$FAKE/164.repo"
  mkpr 165 "scripts/ce.sh"; review 165 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" != *"#164"* ]]
  [[ "$output" == *"#165(t"* ]]
}

@test "positivo: PR cerrado con fork borrado durante el sprint se aparca y el siguiente se mergea" {
  mkpr 166 "scripts/cf.sh"; review 166 APPROVE correctness
  mkpr 167 "scripts/cg.sh"; review 167 APPROVE correctness
  plan_and_grant
  echo CLOSED > "$FAKE/166.state"; echo / > "$FAKE/166.repo"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -q '"reason":"no_abierto"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$(paste -sd, "$FAKE/merged")" = "167" ]
}

@test "AC-11 positivo: borrar un comentario con «should» fuera de los tests no cuenta como aserción eliminada" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 168 scripts/d.sh $'echo a\n# this should go\necho b'
  plan_and_grant
  fix_commit 168 "sed -i '2d' scripts/d.sh"
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  ! grep -q '"reason":"judge_prefiltro_tests_eliminados"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
}

@test "AC-11 block: borrar una línea con «should» en un fichero de test sigue contando como aserción eliminada" {
  jpr 169 tests/t.sh $'echo a\nresult should be 1\necho b'
  plan_and_grant
  fix_commit 169 "sed -i '2d' tests/t.sh"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_prefiltro_tests_eliminados"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "D6 boundary: solo se borran etiquetas merge-sprint:<12 hex>; ni «merge-sprint:x bug», ni comodines, ni «bug»" {
  mkpr 170 "scripts/ch.sh"; review 170 APPROVE correctness
  printf 'merge-sprint:x bug\nbug\nmerge-sprint:*\nmerge-sprint:bbbbbbbbbbbb\n' > "$FAKE/labels"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  grep -q '^label delete merge-sprint:bbbbbbbbbbbb -R' "$FAKE/calls"
  [ "$(grep -c '^label delete' "$FAKE/calls")" -eq 1 ]
}

@test "AC-23 boundary: el workflow solo pausa etiquetas merge-sprint:<12 hex>, no cualquier merge-sprint:*" {
  cat > "$TMPDIR_T/prs.json" <<'JSON'
[{"number":7,"headRefName":"a","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","labels":[{"name":"merge-sprint:abc123abc123"}]},
 {"number":8,"headRefName":"b","mergeable":"CONFLICTING","mergeStateStatus":"DIRTY","labels":[{"name":"merge-sprint:cualquiera"}]}]
JSON
  run auto_rebase_list_step
  [ "$status" -eq 0 ]
  local prs; prs=$(sed -n '/^prs<<EOF$/,/^EOF$/p' "$TMPDIR_T/gh_output" | sed '1d;$d')
  [ "$(jq -c '[.[].number]' <<<"$prs")" = "[8]" ]
}

@test "F5: las reservas consultan el estado del PR en el repo del ejecutor (-R), no en el del directorio" {
  mkpr 171 "scripts/ci.sh"; review 171 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -q '^pr view 171 -R [^ ]* --json state -q .state$' "$FAKE/calls"
  ! grep -q '^pr view 171 --json state' "$FAKE/calls" || false
}

# ── v8: P2 baratos de la segunda revisión independiente ──

@test "P1 boundary: si f5 close falla tras el merge, el MERGED ya está en el ledger una vez y al reconciliar no se duplica" {
  mkpr 180 "scripts/da.sh"; review 180 APPROVE correctness
  echo 'echo OPEN > "$FAKE/180.state"' > "$FAKE/180.on_merge"   # latencia de la API: aún no se ve MERGED
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"f5_close"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$(grep -c '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 1 ]
  [ "$(jq -r .merged "$MERGE_SPRINT_HOME/grant.json")" -eq 1 ]
  echo MERGED > "$FAKE/180.state"; regrant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(grep -c '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 1 ]
  ! grep -q '"reason":"merge_externo"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  [ "$(jq -r .state "$MERGE_SPRINT_HOME"/reservations/*/pr.merge__180.json)" = closed ]
}

@test "P2 boundary: si la consulta de isDraft falla (vacío) no se llama a ready ni el PR vuelve a Draft" {
  mkpr 181 "scripts/db.sh"; review 181 APPROVE correctness; echo 1 > "$FAKE/181.reject"; : > "$FAKE/181.draft"
  plan_and_grant
  run bash "$SCRIPT" run
  grep -q '"reason":"merge_rechazado"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  ! grep -q 'pr ready 181' "$FAKE/calls" || false
  ! grep -q 'pr ready 181 .*--undo' "$FAKE/calls" || false
}

@test "P2 positivo: PR en Draft sigue saliendo de Draft con ready antes del merge" {
  mkpr 182 "scripts/dc.sh"; review 182 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  grep -q 'pr ready 182' "$FAKE/calls"
  grep -qx 182 "$FAKE/merged"
}

@test "P2 block: plan no admite un PR cuya base no es la configurada" {
  mkpr 183 "scripts/dd.sh"; review 183 APPROVE correctness; echo release > "$FAKE/183.base"
  mkpr 184 "scripts/de.sh"; review 184 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" != *"#183"* ]]
  [[ "$output" == *"#184(t"* ]]
}

@test "P2 boundary: grant.json conserva modo 0600 tras actualizar el contador" {
  mkpr 185 "scripts/df.sh"; review 185 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$MERGE_SPRINT_HOME/grant.json")" = 600 ]
}

@test "P2 boundary: la equivalencia del head se calcula contra origin/<BASE>, no contra origin/main fijo" {
  export MERGE_SPRINT_BASE=trunk
  G branch trunk main; G push -q origin trunk
  G switch -q -c feat main; mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"; echo f > "$MERGE_SPRINT_GIT_ROOT/scripts/fa.sh"; G add scripts/fa.sh; G commit -qm feat
  local r; r=$(G rev-parse HEAD)
  G switch -q trunk; echo t > "$MERGE_SPRINT_GIT_ROOT/scripts/tb.sh"; G add scripts/tb.sh; G commit -qm trunk-avanza; G push -q origin trunk
  G switch -q main; echo m > "$MERGE_SPRINT_GIT_ROOT/a.txt"; G commit -qam main-diverge; G push -q origin main
  G switch -q feat; G merge -q --no-edit trunk
  local h; h=$(G rev-parse HEAD)
  echo "$h" > "$FAKE/186.head"; echo "scripts/fa.sh scripts/tb.sh" > "$FAKE/186.files"; echo trunk > "$FAKE/186.base"
  echo "VERDICT: APPROVE pr=186 sha=$r role=correctness tier=2 reviewer=rev-agent author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$TMPDIR_T/rev186.md"
  rr_codex 186 "$TMPDIR_T/rev186.md"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"#186(t"* ]]
}

# ── v9: tercera revisión independiente de la PR #1375 (P1 y P2) ──
killrun_hook() {  # killrun_hook <fichero> : gancho del gh falso que mata con kill -9 el run y sus subprocesos
  cat > "$1" <<'EOF'
p=$PPID; pids=()
while [ "$p" -gt 1 ]; do
  c=$(tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null)
  case "$c" in *merge-sprint.sh*|*f5-state.sh*|*/bin/gh*) pids=("$p" "${pids[@]}") ;; *) break ;; esac
  p=$(awk '{print $4}' "/proc/$p/stat")
done
kill -9 "${pids[@]}"
EOF
}
merged_events() { grep '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep -c "\"pr\":\"$1\""; }
resv_state() { jq -r .state "$MERGE_SPRINT_HOME"/reservations/*/pr.merge__"$1".json; }

@test "P1 positivo: proceso muerto tras el merge, al leer el commit de merge; el siguiente run lo registra una vez" {
  mkpr 200 "scripts/ea.sh"; mkpr 201 "scripts/eb.sh"
  review 200 APPROVE correctness; review 201 APPROVE correctness
  killrun_hook "$FAKE/200.on_mc"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  [ "$(merged_events 200)" -eq 0 ]
  [ "$(resv_state 200)" = submitted ]   # la reserva no se cierra antes del ledger
  mv "$FAKE/200.on_mc" "$TMPDIR_T/200.on_mc.old"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(merged_events 200)" -eq 1 ]
  grep '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep '"pr":"200"' | grep -q '"equivalence":"reconciled"'
  [ "$(paste -sd, "$FAKE/merged")" = "200,201" ]
  [ "$(jq -r .merged "$MERGE_SPRINT_HOME/grant.json")" -eq 2 ]
}

@test "P1 boundary: proceso muerto en f5 close, con el MERGED ya escrito; al reconciliar no se duplica ni se cuenta dos veces" {
  mkpr 202 "scripts/ec.sh"; mkpr 203 "scripts/ed.sh"
  review 202 APPROVE correctness; review 203 APPROVE correctness
  killrun_hook "$FAKE/202.on_f5state"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -ne 0 ]
  [ "$(merged_events 202)" -eq 1 ]
  [ "$(resv_state 202)" = submitted ]
  mv "$FAKE/202.on_f5state" "$TMPDIR_T/202.on_f5state.old"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(merged_events 202)" -eq 1 ]
  [ "$(resv_state 202)" = closed ]
  [ "$(paste -sd, "$FAKE/merged")" = "202,203" ]
  [ "$(jq -r .merged "$MERGE_SPRINT_HOME/grant.json")" -eq 2 ]
}

@test "P1 error: commit de merge ilegible tras el merge para sin escribir un MERGED con commit vacío" {
  mkpr 204 "scripts/ee.sh"; review 204 APPROVE correctness; touch "$FAKE/204.mc_fail"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"merge_commit_ilegible"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ "$(merged_events 204)" -eq 0 ]
  [ "$(resv_state 204)" = submitted ]
}

@test "P1 positivo: SAFE sobre un head que otro merge del sprint dejó detrás de main se re-sincroniza y se mergea sin otro juicio" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 205 scripts/d.sh l1; jpr 206 scripts/e.sh l1
  plan_and_grant
  H0=$(python3 -c 'import json,sys; print(next(p["head"] for p in json.load(open(sys.argv[1]))["prs"] if p["pr"]==205))' "$MERGE_SPRINT_HOME/manifest.json")
  fix_commit 205 'echo l2 >> scripts/d.sh'
  H1=$(git --git-dir="$BARE" rev-parse refs/heads/pr-205)
  # el merge de #206 avanza main como un squash en GitHub; #205 exige rama al día
  cat > "$FAKE/206.on_merge" <<'EOF'
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
c=$(git --git-dir="$BARE" commit-tree "$(git --git-dir="$BARE" rev-parse 'refs/heads/pr-206^{tree}')" -p refs/heads/main -m "squash 206")
git --git-dir="$BARE" update-ref refs/heads/main "$c"
EOF
  touch "$FAKE/205.require_uptodate"
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [ "$(paste -sd, "$FAKE/merged")" = "206" ]
  verdict 205 "$(safe_line 205)"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$FAKE/merged")" = "206,205" ]
  local h2; h2=$(git --git-dir="$BARE" rev-parse refs/heads/pr-205)
  [ "$h2" != "$H1" ]
  grep -q "pr merge 205 .*--match-head-commit $h2" "$FAKE/calls"
  grep '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep '"pr":"205"' | grep '"equivalence":"judge_safe"' | grep -q '"judge_ref"'
}

@test "P2 block: tras main roja, un run con el mismo grant no mergea nada; con un grant nuevo sí" {
  mkpr 207 "scripts/ef.sh"; mkpr 208 "scripts/eg.sh"
  review 207 APPROVE correctness; review 208 APPROVE correctness; echo fail > "$FAKE/main_ci"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$FAKE/merged")" = "207" ]
  echo pass > "$FAKE/main_ci"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ "$(paste -sd, "$FAKE/merged")" = "207" ]
  grep -q '"cause":"main_fail"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  regrant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$FAKE/merged")" = "207,208" ]
}

@test "P2 boundary: un veredicto tardío de una solicitud obsoleta se ignora y el sprint sigue en pausa" {
  judge_setup 209
  fix_commit 209 'echo l3 >> scripts/d.sh'
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  verdict 209 "$(safe_line 209)"   # SAFE para el to anterior (H1)
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [[ "$output" == *"espera al juez"* ]]
  ! grep -q '"reason":"judge_from_to"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  [ ! -e "$FAKE/merged" ]
}

@test "P2 block: estado ilegible al etiquetar para el sprint en vez de dejar el PR sin etiqueta" {
  mkpr 210 "scripts/eh.sh"; review 210 APPROVE correctness
  plan_and_grant
  touch "$FAKE/210.state_fail"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"etiqueta_fallida"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "P2 boundary: el run siguiente a una pausa no re-sincroniza el PR que espera al juez aunque main avance" {
  judge_setup 211
  main_moves z.txt m1
  run bash "$SCRIPT" run
  [ "$status" -eq 6 ]
  [ "$(git --git-dir="$BARE" rev-parse refs/heads/pr-211)" = "$H1" ]
  ! grep '"event":"RESYNC"' "$MERGE_SPRINT_HOME/ledger.jsonl" | grep -q '"pr":"211"' || false
}

@test "P2 error: judge.jsonl manipulado hace fallar run y verify-ledger con exit 4" {
  judge_setup 212
  verdict 212 "$(safe_line 212)"; verdict 999 "JUDGE: STOP otro"
  sed -i '1s/"pr":212/"pr":213/' "$MERGE_SPRINT_HOME/judge.jsonl"
  run bash "$SCRIPT" run
  [ "$status" -eq 4 ]
  run bash "$SCRIPT" verify-ledger
  [ "$status" -eq 4 ]
  [ ! -e "$FAKE/merged" ]
}

@test "P2 block: run con una base distinta de la del manifiesto para por anomalía" {
  mkpr 213 "scripts/ei.sh"; review 213 APPROVE correctness
  plan_and_grant
  MERGE_SPRINT_BASE=trunk run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"base_distinta"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "P2 block: solicitud al juez alterada en el directorio de estado (autores vaciados) para antes de aceptar el SAFE" {
  judge_setup 214
  local f; f=$(find "$MERGE_SPRINT_HOME/judge" -name '214-*.request.json')
  python3 -c 'import json,sys; q=json.load(open(sys.argv[1])); q["authors"]=[]; json.dump(q,open(sys.argv[1],"w"),sort_keys=True,indent=1)' "$f"
  verdict 214 "$(safe_line 214 impl-agent)"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_solicitud_alterada"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "P2 block: delta solo en un commit de merge (sin autor de arreglo) para sin solicitar al juez" {
  export MERGE_SPRINT_JUDGE_POLLS=1
  jpr 215 scripts/d.sh l1; plan_and_grant
  main_moves z.txt m1
  G switch -q pr-215; G merge -q --no-ff --no-commit main
  echo l2 >> "$MERGE_SPRINT_GIT_ROOT/scripts/d.sh"; G add -A
  git -C "$MERGE_SPRINT_GIT_ROOT" -c user.email=f@f -c user.name=fixer -c commit.gpgsign=false commit -qm "merge con arreglo"
  G push -q origin pr-215; G switch -q main
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"judge_fix_author_vacio"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_request
}

@test "P2 block: f5-state.sh distinto del blob del manifiesto para el sprint" {
  echo "# otra versión" >> "$MERGE_SPRINT_GIT_ROOT/scripts/f5-state.sh"; G commit -qam "f5 cambiado"; G push -q origin main
  mkpr 216 "scripts/ej.sh"; review 216 APPROVE correctness
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"reason":"blob_f5"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

# HOLD entre cabezas equivalentes (SE-433, regresión del incidente #1642).
# Estrategia: commits reales A -> B -> C que solo integran main, registro público
# review-register y gh falso. No se simula head_equivalent ni se modifica producción.
# El orden de registro es explícito; no depende de sleeps ni de timestamps distintos.
ms_hold_head() { G rev-parse "origin/pr-$1"; }

ms_hold_review_at() {  # <pr> <sha> <APPROVE|HOLD> [role] [p1]
  local f="$TMPDIR_T/hold-$1-$2-$3-${4:-correctness}.md"
  printf 'VERDICT: %s pr=%s sha=%s role=%s tier=2 reviewer=independent-reviewer author=impl-agent p0=0 p1=%s p2=0 p2_blocking=0\n' \
    "$3" "$1" "$2" "${4:-correctness}" "${5:-0}" > "$f"
  run bash "$SCRIPT" review-register "$1" "$f"
  [ "$status" -eq 0 ]
  if [[ "$3" == APPROVE && "${4:-correctness}" == correctness ]]; then codex_approve "$1" "$2"; fi
}

ms_hold_excluded() {  # <pr>: exclusión estructural y motivo explícito, no solo ausencia en stdout
  python3 - "$MERGE_SPRINT_HOME/manifest.json" "$1" <<'PY'
import json, sys
assert int(sys.argv[2]) not in [p["pr"] for p in json.load(open(sys.argv[1]))["prs"]]
PY
  local reason
  reason=$(printf '%s\n' "$output" | grep "excluida PR $1:")
  [[ "${reason^^}" == *HOLD* ]]
}

ms_hold_parked() {  # <pr>: aparcado por revisión, sin siquiera intentar el merge
  [ ! -s "$FAKE/merged" ]
  run grep -E "^pr merge $1 " "$FAKE/calls"
  [ "$status" -eq 1 ]
  python3 - "$MERGE_SPRINT_HOME/ledger.jsonl" "$1" <<'PY'
import json, sys
events = [json.loads(line) for line in open(sys.argv[1])]
assert any(e.get("event") == "PARK" and e.get("pr") == sys.argv[2]
           and e.get("reason") == "revision" for e in events)
assert not any(e.get("event") == "MERGED" and e.get("pr") == sys.argv[2] for e in events)
PY
}

@test "HOLD-head plan block: HOLD P1 en B excluye aunque A aprobada sea equivalente" {
  v2_repo; v2_pr 230 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 230
  ms_hold_review_at 230 "$(ms_hold_head 230)" HOLD correctness 1
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 230
}

@test "HOLD-head plan block: HOLD en B intermedia manda sobre APPROVE A aunque C no tenga revisión" {
  v2_repo; v2_pr 231 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 231
  local held; held=$(ms_hold_head 231)
  ms_hold_review_at 231 "$held" HOLD correctness 1
  main_moves main-2.txt otro-avance; pr_absorbs_main 231
  [ "$(ms_hold_head 231)" != "$held" ]
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 231
}

@test "HOLD-head run block: HOLD B posterior al grant aparca aunque el manifiesto use APPROVE A" {
  v2_repo; v2_pr 232 feature.txt contenido
  local approved; approved=$(ms_hold_head 232)
  main_moves main-1.txt avance; pr_absorbs_main 232
  plan_and_grant
  grep -q "\"head\":\"$approved\"" "$MERGE_SPRINT_HOME/manifest.json"
  ms_hold_review_at 232 "$(ms_hold_head 232)" HOLD correctness 1
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
  [[ "$output" == *"aparcado #232: revision"* ]]
  ms_hold_parked 232
}

@test "HOLD-head run block: B aparece tras el grant y su HOLD impide fusionarla" {
  v2_repo; v2_pr 233 feature.txt contenido
  plan_and_grant
  main_moves main-1.txt avance; pr_absorbs_main 233
  ms_hold_review_at 233 "$(ms_hold_head 233)" HOLD correctness 1
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  printf '%s\n' "$output"
  [[ "$output" == *"aparcado #233: revision"* ]]
  ms_hold_parked 233
}

@test "HOLD-head negativo: APPROVE A y B equivalente sin HOLD conservan el merge de B" {
  v2_repo; v2_pr 234 feature.txt contenido
  local approved current; approved=$(ms_hold_head 234)
  main_moves main-1.txt avance; pr_absorbs_main 234
  current=$(ms_hold_head 234); [ "$current" != "$approved" ]
  plan_and_grant
  grep -q "\"head\":\"$approved\"" "$MERGE_SPRINT_HOME/manifest.json"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 234 "$FAKE/merged"
  grep -q "^pr merge 234 .*--match-head-commit $current$" "$FAKE/calls"
}

@test "HOLD-head negativo: HOLD antiguo en A seguido de arreglo y APPROVE B permite B" {
  v2_repo; v2_pr 235 feature.txt contenido
  ms_hold_review_at 235 "$(ms_hold_head 235)" HOLD correctness 1
  G switch -q pr-235
  echo corregido > "$MERGE_SPRINT_GIT_ROOT/feature.txt"
  G commit -qam arreglo; G push -q origin pr-235; G switch -q main
  ms_hold_review_at 235 "$(ms_hold_head 235)" APPROVE
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 235 "$FAKE/merged"
}

@test "HOLD-head negativo: HOLD B anterior a APPROVE C no bloquea D equivalente a C" {
  v2_repo; v2_pr 236 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 236
  ms_hold_review_at 236 "$(ms_hold_head 236)" HOLD correctness 1
  main_moves main-2.txt otro-avance; pr_absorbs_main 236
  local approved; approved=$(ms_hold_head 236)
  ms_hold_review_at 236 "$approved" APPROVE
  main_moves main-3.txt tercer-avance; pr_absorbs_main 236
  plan_and_grant
  grep -q "\"head\":\"$approved\"" "$MERGE_SPRINT_HOME/manifest.json"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 236 "$FAKE/merged"
}

@test "HOLD-head negativo: HOLD de otra PR sobre el mismo SHA no veta esta PR" {
  v2_repo; v2_pr 237 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 237
  ms_hold_review_at 999 "$(ms_hold_head 237)" HOLD correctness 1
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 237 "$FAKE/merged"
}

@test "HOLD-head boundary: HOLD tras el grant sobre el mismo head aprobado ya aparca hoy" {
  v2_repo; v2_pr 238 feature.txt contenido
  plan_and_grant
  ms_hold_review_at 238 "$(ms_hold_head 238)" HOLD correctness 1
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [[ "$output" == *"aparcado #238: revision"* ]]
  ms_hold_parked 238
}

@test "HOLD-head invalid: error=sin-revision en VERDICT se rechaza sin registrar una retención real" {
  v2_repo; v2_pr 239 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 239
  local before current; before=$(sha256sum < "$MERGE_SPRINT_HOME/reviews.jsonl")
  current=$(ms_hold_head 239)
  # Contrato ACTUAL: parse_verdict exige fullmatch; no admite el campo error.
  printf 'VERDICT: HOLD pr=239 sha=%s role=correctness tier=2 reviewer=independent-reviewer author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0 error=sin-revision\n' \
    "$current" > "$TMPDIR_T/sin-revision.md"
  run bash "$SCRIPT" review-register 239 "$TMPDIR_T/sin-revision.md"
  [ "$status" -eq 3 ]
  [[ "$output" == *"primera línea sin gramática VERDICT válida"* ]]
  [ "$(sha256sum < "$MERGE_SPRINT_HOME/reviews.jsonl")" = "$before" ]
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 239 "$FAKE/merged"
}

# HOLD entre cabezas equivalentes: tests de la implementación (complementan los de Codex, no los sustituyen).
# Separan las tres comprobaciones (plan, entrada de run y último punto antes de merge_at) para que un mutante
# que quite una sola de ellas haga caer al menos un test.

ms_ledger_count() {  # <evento> <pr> → nº de eventos de ese tipo para esa PR (JSON parseado, no grep del orden de claves)
  python3 -c 'import json,sys; print(sum(1 for l in open(sys.argv[1]) if (e:=json.loads(l)).get("event")==sys.argv[2] and e.get("pr")==sys.argv[3]))' \
    "$MERGE_SPRINT_HOME/ledger.jsonl" "$1" "$2"
}

@test "HOLD-impl run entrada: PR retenida se aparca sin re-sincronizar ni empujar su rama" {
  v2_repo; v2_pr 240 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 240
  plan_and_grant
  local held; held=$(ms_hold_head 240)
  ms_hold_review_at 240 "$held" HOLD correctness 1
  main_moves main-2.txt otro-avance          # la rama queda desfasada: sin la comprobación de entrada, resync la movería
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [[ "$output" == *"aparcado #240: revision"* ]]
  [ "$(ms_hold_head 240)" = "$held" ]
  [ "$(ms_ledger_count RESYNC 240)" = 0 ]
  ms_hold_parked 240
}

@test "HOLD-impl run merge_at: HOLD sobre la cabeza re-sincronizada durante el run impide el merge" {
  v2_repo; v2_pr 241 feature.txt contenido
  main_moves main-1.txt avance
  plan_and_grant
  # Una revisora registra HOLD sobre la cabeza que empuja resync, entre el push y el merge (hook real del remoto).
  cat > "$BARE/hooks/post-receive" <<HOOK
#!/usr/bin/env bash
while read -r _ new ref; do
  [[ "\$ref" == refs/heads/pr-241 ]] || continue
  printf 'VERDICT: HOLD pr=241 sha=%s role=correctness tier=2 reviewer=independent-reviewer author=impl-agent p0=0 p1=1 p2=0 p2_blocking=0\n' "\$new" > "$TMPDIR_T/late-hold.md"
  bash "$SCRIPT" review-register 241 "$TMPDIR_T/late-hold.md" >/dev/null
done
HOOK
  chmod +x "$BARE/hooks/post-receive"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ "$(ms_ledger_count RESYNC 241)" -ge 1 ]   # el HOLD llegó durante el run, tras el push de resync
  grep -q '"verdict":"HOLD"' "$MERGE_SPRINT_HOME/reviews.jsonl"
  [[ "$output" == *"aparcado #241: revision"* ]]
  ms_hold_parked 241
}

@test "HOLD-impl block: re-aprobar A (ancestro de la B intermedia retenida) con el mismo rol no levanta el HOLD (PR #1653 P1-1)" {
  v2_repo; v2_pr 242 feature.txt contenido
  local approved; approved=$(ms_hold_head 242)
  main_moves main-1.txt avance; pr_absorbs_main 242
  ms_hold_review_at 242 "$(ms_hold_head 242)" HOLD correctness 1
  ms_hold_review_at 242 "$approved" APPROVE correctness   # otra revisora del mismo rol, sin ningún arreglo
  main_moves main-2.txt otro-avance; pr_absorbs_main 242
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 242
}

@test "HOLD-impl negativo: arreglo sobre la B retenida y APPROVE del mismo rol levantan el HOLD aunque la cabeza avance" {
  v2_repo; v2_pr 246 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 246
  ms_hold_review_at 246 "$(ms_hold_head 246)" HOLD correctness 1
  G switch -q pr-246
  echo corregido > "$MERGE_SPRINT_GIT_ROOT/feature.txt"
  G commit -qam arreglo; G push -q origin pr-246; G switch -q main
  local fixed; fixed=$(ms_hold_head 246)
  ms_hold_review_at 246 "$fixed" APPROVE correctness
  main_moves main-2.txt otro-avance; pr_absorbs_main 246
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" != *"excluida PR 246"* ]]
  grep -q "\"head\":\"$fixed\"" "$MERGE_SPRINT_HOME/manifest.json"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 246 "$FAKE/merged"
}

@test "HOLD-impl fail-closed: HOLD sobre un sha que git no conoce no se levanta con un APPROVE posterior" {
  v2_repo; v2_pr 247 feature.txt contenido
  local approved; approved=$(ms_hold_head 247)
  main_moves main-1.txt avance; pr_absorbs_main 247
  ms_hold_review_at 247 "$(printf 'e%.0s' {1..40})" HOLD correctness 1   # git no puede decidir la ancestría
  ms_hold_review_at 247 "$approved" APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 247
}

@test "HOLD-impl fail-closed: argumentos inválidos de hold_blocks retienen en vez de dar «libre»" {
  local fn="$TMPDIR_T/hold_blocks.sh"
  sed -n '/^hold_blocks() {/,/^}/p' "$SCRIPT" > "$fn"
  [ -s "$fn" ]
  REG="$TMPDIR_T/reg.jsonl"; GITROOT="$TMPDIR_T"; : > "$REG"
  source "$fn"
  run hold_blocks no-numero "$(printf 'a%.0s' {1..40})" "$(printf 'a%.0s' {1..40})"
  [ "$status" -eq 0 ]          # 0 = retiene
  run hold_blocks 1 "$(printf 'a%.0s' {1..40})" "$(printf 'a%.0s' {1..40})"
  [ "$status" -eq 1 ]          # control: registro vacío y PR válida → libre
}

@test "HOLD-impl block: APPROVE posterior de otro rol no levanta el HOLD de una B intermedia" {
  v2_repo; v2_pr 243 feature.txt contenido
  local approved; approved=$(ms_hold_head 243)
  main_moves main-1.txt avance; pr_absorbs_main 243
  ms_hold_review_at 243 "$(ms_hold_head 243)" HOLD security 1
  ms_hold_review_at 243 "$approved" APPROVE correctness
  main_moves main-2.txt otro-avance; pr_absorbs_main 243
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 243
}

@test "HOLD-impl fail-closed: HOLD con el informe alterado sigue reteniendo" {
  v2_repo; v2_pr 244 feature.txt contenido
  main_moves main-1.txt avance; pr_absorbs_main 244
  ms_hold_review_at 244 "$(ms_hold_head 244)" HOLD correctness 1
  local f; f=$(python3 -c 'import json,sys; print([json.loads(l) for l in open(sys.argv[1])][-1]["file"])' "$MERGE_SPRINT_HOME/reviews.jsonl")
  echo "VERDICT: APPROVE manipulado" > "$f"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 244
}

@test "HOLD-impl block: HOLD sobre la cabeza actual retiene aunque después se reapruebe A con el mismo rol" {
  v2_repo; v2_pr 245 feature.txt contenido
  local approved; approved=$(ms_hold_head 245)
  main_moves main-1.txt avance; pr_absorbs_main 245
  ms_hold_review_at 245 "$(ms_hold_head 245)" HOLD correctness 1
  ms_hold_review_at 245 "$approved" APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  ms_hold_excluded 245
}

# Codex en todos los tiers (decisión de la operadora, 2026-12-10: «Todos los tiers»).
@test "Codex todos los tiers: PR tier 1 con CI verde y sin APPROVE de Codex no entra ni se fusiona" {
  export CODEX_FIXTURE=0
  mkpr 301 "docs/codex-t1.md"; review 301 APPROVE correctness
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"excluida PR 301: falta APPROVE de Codex sobre SHA exacto"* ]]
  [[ "$output" != *"#301("* ]]
  grep -q '"reason":"codex_falta"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  [ ! -e "$FAKE/merged" ]
}

@test "Codex todos los tiers: APPROVE de Codex sobre otro SHA no equivalente no basta" {
  export CODEX_FIXTURE=0
  mkpr 302 "docs/codex-t1b.md"; review 302 APPROVE correctness
  codex_approve 302 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [[ "$output" == *"excluida PR 302: falta APPROVE de Codex sobre SHA exacto"* ]]
  [[ "$output" != *"#302("* ]]
  [ ! -e "$FAKE/merged" ]
}

@test "Codex todos los tiers: APPROVE de Codex sobre el SHA exacto entra en el plan y se fusiona" {
  export CODEX_FIXTURE=0
  mkpr 303 "docs/codex-t1c.md"; review 303 APPROVE correctness
  codex_approve 303 "$(sha_of 303)"
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -qx 303 "$FAKE/merged"
}

@test "Codex todos los tiers: run no fusiona si el recibo de Codex desaparece tras el plan" {
  export CODEX_FIXTURE=0
  mkpr 304 "docs/codex-t1d.md"; review 304 APPROVE correctness
  codex_approve 304 "$(sha_of 304)"
  plan_and_grant
  : > "$MERGE_SPRINT_HOME/external.jsonl"
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  [[ "$output" == *"aparcado #304: codex_falta"* ]]
}

# Tier 4 conserva el SHA exacto del OK externo (revisión r1 de la pieza 3, hallazgo 1): un recibo de Codex sobre el
# SHA anterior al resync no basta, aunque el diff propio sea equivalente (eso solo vale en tiers 1-3).
@test "Codex tier 4: tras un resync, el recibo del SHA anterior no basta; tier4_gate exige el SHA exacto" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  v2_repo; v2_pr 310 b310.txt pr310
  echo "infra/tier4.py" > "$FAKE/310.files"
  local s; s=$(git --git-dir="$BARE" rev-parse refs/heads/pr-310)
  echo "VERDICT: APPROVE pr=310 sha=$s role=security tier=4 reviewer=rev-security author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0" > "$TMPDIR_T/r310s.md"
  bash "$SCRIPT" review-register 310 "$TMPDIR_T/r310s.md"
  main_moves c310.txt main310
  plan_and_grant
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/merged" ]
  grep -q '"reason":"tier4_gate"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}
