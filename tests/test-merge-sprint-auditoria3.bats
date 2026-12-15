#!/usr/bin/env bats
# Ref: docs/specs/SE-433-merge-sprint.spec.md · auditoría externa 3 de las fusiones (2026-12-14), hallazgos 6, 7, 10 y P2
# Cada prueba exige el motivo concreto de la parada, no solo la ausencia de fusión (P2 de la auditoría).

SCRIPT="scripts/merge-sprint.sh"
load helpers/merge-sprint-unguarded

setup() {
  TMPDIR_T="$(mktemp -d)"
  export MERGE_SPRINT_TEST_MODE=2
  export MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0   # los tests v1 no re-sincronizan; los v2 lo activan con v2_repo
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\n' > "$MERGE_SPRINT_POLICY"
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
  "pr checks") [[ -f "$F/$3.on_checks" ]] && bash "$F/$3.on_checks"
               if [[ -f "$F/$3.checks_raw" ]]; then cat "$F/$3.checks_raw"; else printf 'CI\t%s\n' "$(cat "$F/$3.checks" 2>/dev/null || echo pass)"; fi ;;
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
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*protection/required_status_checks*) cat "$F/required" 2>/dev/null ;;
      api*/issues/*/events*) n=$(sed -E 's|.*/issues/([0-9]+)/events.*|\1|' <<<"$a"); cat "$F/$n.reopens" 2>/dev/null || echo 0 ;;
      api*pulls/*/reviews*) n=$(sed -E 's|.*/pulls/([0-9]+)/reviews.*|\1|' <<<"$a"); [[ ! -f "$F/$n.reviews" ]] || cat "$F/$n.reviews" ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;   # ci_full (tier 4)
      api*check-runs*)
        if [[ -f "$F/main_ci.json" ]]; then   # filtro --jq REAL del ejecutor sobre check-runs de verdad
          expr=""; prev=""; pag=0; for x in "$@"; do [[ "$prev" == --jq ]] && expr="$x"; [[ "$x" == --paginate ]] && pag=1; prev="$x"; done
          jq -r "$expr" "$F/main_ci.json"          # página 1
          # con --paginate, GitHub entrega también las páginas siguientes; sin él, solo la primera
          if (( pag )); then for p in "$F"/main_ci.p*.json; do if [[ -f "$p" ]]; then jq -r "$expr" "$p"; fi; done; fi
        else cat "$F/main_ci" 2>/dev/null || echo pass; fi ;;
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

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }

mkpr() {  # mkpr <n> <ficheros>
  sha_of "$1" > "$FAKE/$1.head"; echo "$2" > "$FAKE/$1.files"
}

review() {  # review <n> <verdict> <role> [reviewer] [p1]
  local f="$TMPDIR_T/rev-$1-$3.md"
  echo "VERDICT: $2 pr=$1 sha=$(sha_of "$1") role=$3 tier=2 reviewer=${4:-rev-agent} author=impl-agent p0=0 p1=${5:-0} p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register "$1" "$f"
}

plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ]
  local d; d=$(echo "$output" | sed -n 's/^digest: //p')
  run bash "$SCRIPT" grant "$d"; [ "$status" -eq 0 ]
}

mkgreen() {  # mkgreen <n> <fichero>: PR con revisión APPROVE listo para plan+grant
  mkpr "$1" "$2"; review "$1" APPROVE correctness
}
run_sprint() { plan_and_grant; run bash "$SCRIPT" run; }
cr() {  # cr <conclusión> → check-run completado con esa conclusión
  printf '{"name":"w","status":"completed","conclusion":"%s"}' "$1"
}

# ── Hallazgo 6: required_ok solo da pass con resultados completos y satisfactorios ──
@test "A3-6a block: check obligatorio cancelado no es verde (ci_roja, sin merge)" {
  mkgreen 301 "scripts/a1.sh"; printf 'CI\tcancel\n' > "$FAKE/301.checks_raw"
  run_sprint
  [ ! -s "$FAKE/merged" ]
  grep -q '"reason":"ci_roja"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-6b block: estado desconocido de un check no es verde (ci_pendiente, sin merge)" {
  mkgreen 302 "scripts/a2.sh"; printf 'CI\tmisterio\n' > "$FAKE/302.checks_raw"
  run_sprint
  [ ! -s "$FAKE/merged" ]
  grep -q '"reason":"ci_pendiente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-6c block: resultado parcial (un pass y un check sin estado) no es verde" {
  mkgreen 303 "scripts/a3.sh"; printf 'CI\tpass\nlint\t\n' > "$FAKE/303.checks_raw"
  run_sprint
  [ ! -s "$FAKE/merged" ]
  grep -q '"reason":"ci_pendiente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-6d positivo: pass y skipping sí son verdes y fusiona" {
  mkgreen 304 "scripts/a4.sh"; printf 'CI\tpass\nopt\tskipping\n' > "$FAKE/304.checks_raw"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "304" ]
}

# ── Hallazgo 7: main_ci no trata stale/action_required como verde y recorre todas las páginas ──
@test "A3-7a block: check-run de main en action_required para el sprint (main_fail)" {
  mkgreen 311 "scripts/b1.sh"; mkgreen 312 "scripts/b2.sh"
  printf '{"check_runs":[%s,%s]}' "$(cr success)" "$(cr action_required)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "311" ]
  grep -q '"reason":"main_fail"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-7b block: check-run de main en stale para el sprint (main_fail)" {
  mkgreen 313 "scripts/b3.sh"; mkgreen 314 "scripts/b4.sh"
  printf '{"check_runs":[%s,%s]}' "$(cr success)" "$(cr stale)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "313" ]
  grep -q '"reason":"main_fail"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-7c block: un fallo en la segunda página de check-runs de main para el sprint" {
  mkgreen 315 "scripts/b5.sh"; mkgreen 316 "scripts/b6.sh"
  printf '{"check_runs":[%s]}' "$(cr success)" > "$FAKE/main_ci.json"
  printf '{"check_runs":[%s]}' "$(cr failure)" > "$FAKE/main_ci.p2.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "315" ]
  grep -q '"reason":"main_fail"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-7d positivo: todas las páginas en success siguen fusionando" {
  mkgreen 317 "scripts/b7.sh"; mkgreen 318 "scripts/b8.sh"
  printf '{"check_runs":[%s]}' "$(cr success)" > "$FAKE/main_ci.json"
  printf '{"check_runs":[%s]}' "$(cr success)" > "$FAKE/main_ci.p2.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "317,318" ]
}

# ── Hallazgo 10: un HOLD registrado durante la espera de CI se ve en la decisión final (modo ordinario) ──
@test "A3-10 block: HOLD registrado mientras se espera la CI impide el merge (hold_vigente)" {
  mkgreen 321 "scripts/c1.sh"
  plan_and_grant
  hold="$TMPDIR_T/hold-321.md"
  echo "VERDICT: HOLD pr=321 sha=$(sha_of 321) role=security tier=2 reviewer=otra author=impl-agent p0=0 p1=1 p2=0 p2_blocking=0" > "$hold"
  printf '#!/usr/bin/env bash\nrm -f "$0"\nbash "%s" review-register 321 "%s" >/dev/null 2>&1\n' "$SCRIPT" "$hold" > "$FAKE/321.on_checks"
  run bash "$SCRIPT" run
  [ ! -s "$FAKE/merged" ]
  grep -q '"reason":"hold_vigente"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

# ── P2: la procedencia del tercero se conserva en el ledger (no se antepone human: a una referencia de Codex) ──
external_approve() {  # recibo de Codex ligado a la cabeza actual (mismo formato que test-merge-sprint.bats)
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

@test "A3-P2 la atribución codex: del manifiesto llega intacta al ledger (tier 4 real)" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\n' > "$MERGE_SPRINT_POLICY"
  mkpr 331 infra/tier4.py; review 331 APPROVE correctness; review 331 APPROVE security
  external_approve 331
  run_sprint

  [ "$(paste -sd, "$FAKE/merged")" = "331" ]
  tp=$(jq -r 'select(.event=="MERGED" and (.pr|tostring)=="331") | .third_party' "$MERGE_SPRINT_HOME/ledger.jsonl")
  [[ "$tp" == codex:* ]]
  [[ "$tp" != human:* ]]
}

# ── Hallazgo 7 (decisión): skipped y neutral en main no son rojos (jobs filtrados por ruta) ──
@test "A3-7e positivo: check-runs de main en skipped y neutral siguen fusionando" {
  mkgreen 341 "scripts/d1.sh"; mkgreen 342 "scripts/d2.sh"
  printf '{"check_runs":[%s,%s,%s]}' "$(cr success)" "$(cr skipped)" "$(cr neutral)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "341,342" ]
}

# ── P2 de la revisora: la rama de status del filtro de main_ci y startup_failure necesitan prueba que las mate ──
@test "A3-7f block: check-run de main en in_progress que ya trae conclusion no es verde (main_pending)" {
  mkgreen 351 "scripts/e1.sh"; mkgreen 352 "scripts/e2.sh"
  printf '{"check_runs":[%s,{"name":"w","status":"in_progress","conclusion":"success"}]}' "$(cr success)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "351" ]
  grep -q '"reason":"main_pending"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-7g block: check-run de main en queued con conclusion no es verde (main_pending)" {
  mkgreen 353 "scripts/e3.sh"; mkgreen 354 "scripts/e4.sh"
  printf '{"check_runs":[%s,{"name":"w","status":"queued","conclusion":"success"}]}' "$(cr success)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "353" ]
  grep -q '"reason":"main_pending"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "A3-7h block: check-run de main en startup_failure para el sprint (main_fail)" {
  mkgreen 355 "scripts/e5.sh"; mkgreen 356 "scripts/e6.sh"
  printf '{"check_runs":[%s,%s]}' "$(cr success)" "$(cr startup_failure)" > "$FAKE/main_ci.json"
  run_sprint
  [ "$(paste -sd, "$FAKE/merged")" = "355" ]
  grep -q '"reason":"main_fail"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}
