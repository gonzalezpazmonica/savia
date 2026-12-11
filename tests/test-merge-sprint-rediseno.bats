#!/usr/bin/env bats
# Rediseño de merge_at (docs/propuestas/merge-sprint-rediseno-20261211.md): un caso por invariante, de extremo a
# extremo contra un gh falso y un `date` falso. Cada test cita la invariante que prueba.
#   I1 grant/TTL/STOP revalidados junto al efecto · I2 un gate fallido no deja rastro · I4 Codex sobre el SHA exacto
#   I5 --match-head-commit · I6 incidente tras revocar (serie) · I7 ídem en cola · I8 el STOP no se pierde.
# Convención: toda negación lleva `|| false` (un `!` suelto a mitad de test no hace fallar a bats).
# El `date` falso se dispara con `date -u +%FT%TZ`, la hora que escribe `f5 reserve`: ocurre entre la revalidación
# previa a la reserva y el sello, así las ventanas se fijan por el orden real de llamadas, sin tocar f5-state.sh.

SCRIPT="scripts/merge-sprint.sh"
load helpers/merge-sprint-unguarded
load helpers/merge-sprint-codex

setup() {
  TMPDIR_T=$(mktemp -d)
  export MERGE_SPRINT_TEST_MODE=2 MERGE_SPRINT_HOME="$TMPDIR_T/state"
  export MERGE_SPRINT_POLICY="$TMPDIR_T/policy.conf"
  export MERGE_SPRINT_POLL_S=0 MERGE_SPRINT_MAIN_POLLS=2 MERGE_SPRINT_CI_POLLS=1 MERGE_SPRINT_CI_SETTLE_S=0
  export MERGE_SPRINT_RESYNC=0
  printf 'allowed_tiers=1,2,3\nttl_hours=12\nmax_merges=40\nmax_prs=50\nexternal_bin=/bin/false\ndelegation_policy_sha256=\n' > "$MERGE_SPRINT_POLICY"
  export FAKE="$TMPDIR_T/gh-state"; mkdir -p "$FAKE" "$TMPDIR_T/bin"
  cat > "$TMPDIR_T/bin/gh" <<'GH'
#!/usr/bin/env bash
F="$FAKE"; a="$*"; printf '%s\n' "$a" >> "$F/calls"
case "$1 $2" in
  "pr list") ls "$F" | sed -n 's/^\([0-9]*\)\.head$/\1/p' | while read -r n; do [[ "$(cat "$F/$n.state" 2>/dev/null || echo OPEN)" == OPEN ]] && echo "$n"; done | sort -n ;;
  "pr view")
    n=$3
    case "$a" in
      *headRefOid*) cat "$F/$n.head" ;;
      *headRefName*) echo "branch-$n" ;;
      *baseRefName*) echo main ;;
      *headRepository*) echo owner/repo ;;
      *mergeStateStatus*) echo CLEAN ;;
      *isDraft*)
        if [[ -f "$F/isdraft_hook" ]]; then bash "$F/isdraft_hook"; rm -f "$F/isdraft_hook"; fi
        [[ -f "$F/$n.draft" ]] && echo true || echo false ;;
      *mergedBy*) echo executor ;;
      *mergeCommit*) printf 'c%039d\n' "$n" ;;
      *'--json id'*) echo "PR_node_$n" ;;
      *state*) cat "$F/$n.state" 2>/dev/null || echo OPEN ;;
    esac ;;
  "pr diff") cat "$F/$3.files" ;;
  "pr checks")
    if [[ -f "$F/checks_hook" ]]; then bash "$F/checks_hook" >/dev/null; fi
    printf 'CI\tpass\n' ;;
  "pr ready"|"label create"|"label delete") exit 0 ;;
  "pr edit") exit 1 ;;
  "pr merge")
    [[ ! -f "$F/$3.before_merge" ]] || bash "$F/$3.before_merge"
    printf '%s\n' "$3" >> "$F/sent"
    echo MERGED > "$F/$3.state"
    exit 0 ;;
  *)
    case "$a" in
      api*protection/required_status_checks*) echo CI ;;
      api*pulls/*/files*) n=$(sed -E 's|.*/pulls/([0-9]+)/files.*|\1|' <<<"$a"); while IFS= read -r p; do [[ -n "$p" ]] && printf 'M\t%s\t\n' "$p"; done < "$F/$n.files" ;;
      api*pulls/*/reviews*) exit 0 ;;
      api*/issues/*/events*) echo 0 ;;
      api*check-runs*'.name,.status,.conclusion'*) printf 'CI\tcompleted\tsuccess\n' ;;
      api*check-runs*) echo pass ;;
      "api graphql"*)
        case "$a" in
          *mergeQueue*) echo SQUASH ;;
          *isInMergeQueue*) [[ -e "$F/queued" ]] && echo true || echo false ;;
          *enqueuePullRequest*) touch "$F/queued"; echo enqueue >> "$F/sent"; [[ ! -f "$F/after_enqueue" ]] || bash "$F/after_enqueue" ;;
          *dequeuePullRequest*|*disablePullRequestAutoMerge*) rm -f "$F/queued" ;;
          *) exit 1 ;;
        esac ;;
      "api user"*) echo executor ;;
      api\ -X\ POST\ repos/*/issues/*/labels*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
esac
GH
  cat > "$TMPDIR_T/bin/date" <<'DATE'
#!/usr/bin/env bash
if [[ "$1" == -u && "$2" == +%FT%TZ && -z "${DATE_BUSY:-}" && -f "$FAKE/on_reserve" ]]; then
  DATE_BUSY=1 bash "$FAKE/on_reserve"
fi
if [[ "$1" == +%s && -f "$FAKE/clock_jump" ]]; then echo 4102444800; exit 0; fi   # año 2100: el grant ha caducado
exec /usr/bin/date "$@"
DATE
  chmod +x "$TMPDIR_T/bin/gh" "$TMPDIR_T/bin/date"; export GH="$TMPDIR_T/bin/gh"; export PATH="$TMPDIR_T/bin:$PATH"
  export BARE="$TMPDIR_T/origin.git"; git init -q --bare "$BARE"
  export MERGE_SPRINT_GIT_ROOT="$TMPDIR_T/clone"; git clone -q "$BARE" "$MERGE_SPRINT_GIT_ROOT" 2>/dev/null
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.email test@example.invalid
  git -C "$MERGE_SPRINT_GIT_ROOT" config user.name test
  git -C "$MERGE_SPRINT_GIT_ROOT" config commit.gpgsign false
  mkdir -p "$MERGE_SPRINT_GIT_ROOT/scripts"
  ms_unguarded_root "$TMPDIR_T/uroot" || return 1
  SCRIPT="$MS_UNGUARDED/scripts/merge-sprint.sh"; export SCRIPT
  cp "$SCRIPT" scripts/risk-tier.py scripts/f5-state.sh scripts/merge-registry-resolve.py "$MERGE_SPRINT_GIT_ROOT/scripts/"
  echo base > "$MERGE_SPRINT_GIT_ROOT/base.txt"
  git -C "$MERGE_SPRINT_GIT_ROOT" add base.txt scripts
  git -C "$MERGE_SPRINT_GIT_ROOT" commit -qm base
  git -C "$MERGE_SPRINT_GIT_ROOT" branch -M main
  git -C "$MERGE_SPRINT_GIT_ROOT" push -q origin main
  echo CI > "$FAKE/required"
}

teardown() { rm -rf "$TMPDIR_T"; }

sha_of() { printf '%040d' "$1" | tr 0 a; }
mkpr() { sha_of "$1" > "$FAKE/$1.head"; echo "$2" > "$FAKE/$1.files"; }
review() {   # review <pr> [sin-codex]: APPROVE de correctness y, salvo petición, Codex sobre el SHA exacto
  local f="$TMPDIR_T/review-$1.md"
  echo "VERDICT: APPROVE pr=$1 sha=$(sha_of "$1") role=correctness tier=2 reviewer=independent author=implementer p0=0 p1=0 p2=0 p2_blocking=0" > "$f"
  bash "$SCRIPT" review-register "$1" "$f" >/dev/null
  [[ "${2:-}" == sin-codex ]] || codex_approve "$1" "$(sha_of "$1")"
}
plan_and_grant() {
  run bash "$SCRIPT" plan; [ "$status" -eq 0 ]
  local digest; digest=$(sed -n 's/^digest: //p' <<<"$output")
  run bash "$SCRIPT" grant "$digest"; [ "$status" -eq 0 ]
}
revoke_cmd() { printf 'bash "%s" revoke >/dev/null\n' "$SCRIPT"; }
no_submitted_reservation() {
  ! grep -rl '"state":"submitted"' "$MERGE_SPRINT_HOME/reservations" 2>/dev/null || false
}
manifest_prs() { python3 -c 'import json,sys; print(" ".join(str(p["pr"]) for p in json.load(open(sys.argv[1]))["prs"]))' "$MERGE_SPRINT_HOME/manifest.json"; }

# ── I1 / I2: revalidación junto al efecto ──

@test "I1/I2 revocación tras la lectura de isDraft y antes de reservar: sin orden, sin reserva, la PR vuelve a Draft" {
  mkpr 801 scripts/a.py; review 801; touch "$FAKE/801.draft"
  plan_and_grant
  revoke_cmd > "$FAKE/isdraft_hook"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/sent" ]
  ! grep -q '^pr merge' "$FAKE/calls" || false
  no_submitted_reservation
  grep -q 'pr ready 801.*--undo' "$FAKE/calls"
}

@test "I1/I2 revocación entre reservar y sellar: sin orden, la reserva se libera, Draft restaurada" {
  mkpr 802 scripts/b.py; review 802; touch "$FAKE/802.draft"
  plan_and_grant
  revoke_cmd > "$FAKE/on_reserve"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/sent" ]
  ! grep -q '^pr merge' "$FAKE/calls" || false
  no_submitted_reservation
  ! ls "$MERGE_SPRINT_HOME"/reservations/*/pr.merge__802.json 2>/dev/null || false
  grep -q 'pr ready 802.*--undo' "$FAKE/calls"
  grep -q 'revalidacion_final' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "I1 el TTL caduca entre reservar y sellar: sin orden y STOP ttl" {
  mkpr 803 scripts/c.py; review 803
  plan_and_grant
  echo 'touch "'"$FAKE"'/clock_jump"' > "$FAKE/on_reserve"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/sent" ]
  grep -q '"reason":"ttl"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_submitted_reservation
}

@test "I1 un STOP manual (vacío) creado entre reservar y sellar impide la orden" {
  mkpr 804 scripts/d.py; review 804
  plan_and_grant
  echo ": > \"$MERGE_SPRINT_HOME/STOP\"" > "$FAKE/on_reserve"
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  [ ! -e "$FAKE/sent" ]
  grep -q '"reason":"manual"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  no_submitted_reservation
}

@test "I2 una reserva liberada por un gate fallido no reconcilia después una fusión ajena como propia" {
  mkpr 805 scripts/e.py; review 805
  plan_and_grant
  digest=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["digest"])' "$MERGE_SPRINT_HOME/grant.json")
  revoke_cmd > "$FAKE/on_reserve"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/sent" ]
  rm -f "$FAKE/on_reserve"
  run bash "$SCRIPT" grant "$digest"; [ "$status" -eq 0 ]
  echo MERGED > "$FAKE/805.state"     # alguien la fusiona fuera del sprint
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  ! grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  grep -q 'merge_externo' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "I1/I2 modo cola: la revocación antes del sello no encola, libera la reserva y devuelve a Draft" {
  mkpr 806 scripts/f.py; review 806; touch "$FAKE/806.draft"
  plan_and_grant
  export MERGE_SPRINT_QUEUE=1
  revoke_cmd > "$FAKE/on_reserve"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  [ ! -e "$FAKE/sent" ]
  ! grep -q 'enqueuePullRequest' "$FAKE/calls" || false
  no_submitted_reservation
  grep -q 'pr ready 806.*--undo' "$FAKE/calls"
}

# ── I4: Codex sobre el SHA exacto en todos los tiers ──

@test "I4 plan: una PR de tier 2 sin Codex no entra; la que lo tiene sobre el SHA exacto sí" {
  mkpr 811 scripts/g.py; review 811
  mkpr 812 scripts/h.py; review 812 sin-codex
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [ "$(manifest_prs)" = 811 ]
  [[ "$output" == *"falta APPROVE de Codex sobre SHA exacto"* ]]
}

@test "I4 plan: un recibo de Codex sobre otro SHA (incluido uno abreviado) no cubre la cabeza" {
  mkpr 813 scripts/i.py; review 813 sin-codex
  codex_approve 813 "$(sha_of 813 | cut -c1-9)"
  codex_approve 813 "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ]
  [ -z "$(manifest_prs)" ]
}

@test "I4 run: si el recibo de Codex deja de valer tras el plan, la PR se aparca codex_falta y no se fusiona" {
  mkpr 814 scripts/j.py; review 814
  plan_and_grant
  sed -i 's|^external_bin=.*|external_bin=/bin/true|' "$MERGE_SPRINT_POLICY"
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/sent" ]
  [[ "$output" == *"aparcado #814: codex_falta"* ]]
}

@test "I4 merge_at: el recibo invalidado mientras se espera la CI aparca codex_obsoleto sin reservar" {
  mkpr 815 scripts/k.py; review 815
  plan_and_grant
  echo "sed -i 's|^external_bin=.*|external_bin=/bin/true|' \"$MERGE_SPRINT_POLICY\"" > "$FAKE/checks_hook"
  run bash "$SCRIPT" run
  [ ! -e "$FAKE/sent" ]
  [[ "$output" == *"aparcado #815: codex_obsoleto"* ]]
  no_submitted_reservation
}

# ── I5 / I6: serie, orden fijada al SHA e incidente tras revocar ──

@test "I5/I6 serie: la orden fija el SHA; si se revoca antes de que GitHub fusione, queda MERGE_SENT, MERGED e INCIDENT, sin revert" {
  mkpr 821 scripts/l.py; review 821
  plan_and_grant
  printf 'bash "%s" revoke >/dev/null\nprintf "%%s\\n" "revocacion confirmada tras el envio: detalle completo" > "%s/STOP"\n' "$SCRIPT" "$MERGE_SPRINT_HOME" > "$FAKE/821.before_merge"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q "pr merge 821 .*--squash --match-head-commit $(sha_of 821)" "$FAKE/calls"
  grep -q '"event":"MERGE_SENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q 'revocacion confirmada tras el envio: detalle completo' "$MERGE_SPRINT_HOME/ledger.jsonl"
  ! grep -qi 'revert' "$FAKE/calls" || false
  grep -rq '"state":"closed"' "$MERGE_SPRINT_HOME/reservations"
}

@test "I6 serie: sin revocación no hay INCIDENT y la fusión se registra una vez" {
  mkpr 822 scripts/m.py; review 822
  plan_and_grant
  run bash "$SCRIPT" run
  [ "$status" -eq 0 ]
  grep -q '"event":"MERGE_SENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  ! grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl" || false
  [ "$(grep -c '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl")" -eq 1 ]
}

# ── I7: cola ──

@test "I7 cola: MERGED tras revocar registra MERGE_SENT, INCIDENT y MERGED, y sale con 5" {
  mkpr 831 scripts/n.py; review 831
  plan_and_grant
  export MERGE_SPRINT_QUEUE=1
  printf 'bash "%s" revoke >/dev/null\nprintf "%%s\\n" "revocacion en cola: detalle completo" > "%s/STOP"\necho MERGED > "%s/831.state"\nrm -f "%s/queued"\n' "$SCRIPT" "$MERGE_SPRINT_HOME" "$FAKE" "$FAKE" > "$FAKE/after_enqueue"
  run bash "$SCRIPT" run
  [ "$status" -eq 5 ]
  grep -q '"event":"MERGE_SENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"INCIDENT"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q '"event":"MERGED"' "$MERGE_SPRINT_HOME/ledger.jsonl"
  grep -q 'revocacion en cola: detalle completo' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

# ── I8: el STOP no se pierde ──

@test "I8 halt conserva un STOP con contenido y escribe el motivo cuando no hay STOP" {
  halt_body=$(awk '$0 ~ /^halt\(\) \{/ {p=1} p {print} p && /^}/ {exit}' "$BATS_TEST_DIRNAME/../scripts/merge-sprint.sh")
  eval "$halt_body"
  STOPF="$BATS_TEST_TMPDIR/STOP"
  halt primero
  [ "$(cat "$STOPF")" = primero ]
  halt segundo
  [ "$(cat "$STOPF")" = primero ]
}
