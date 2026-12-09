#!/usr/bin/env bats

SCRIPT=""

setup() {
  T="$BATS_TEST_TMPDIR/authority"
  mkdir -p "$T/repo" "$T/bin" "$T/home"
  export T TMPDIR="$BATS_TEST_TMPDIR" HOME="$T/home"
  export MERGE_SPRINT_TEST_MODE=0 MERGE_SPRINT_HOME="$T/state"
  unset MERGE_SPRINT_POLICY MERGE_SPRINT_GIT_ROOT MERGE_SPRINT_APPROVAL_POLICY \
    MERGE_SPRINT_REPO MERGE_SPRINT_BASE MERGE_SPRINT_ORCHESTRATOR \
    MERGE_SPRINT_EXTERNAL_BIN MERGE_SPRINT_QUEUE MERGE_SPRINT_RESYNC
  SCRIPT="$T/repo/scripts/merge-sprint.sh"

  mkdir -p "$T/repo/scripts" "$T/repo/config"
  cp scripts/merge-sprint.sh scripts/merge-sprint-policy.py scripts/derived.sh \
    scripts/derived-paths.txt scripts/risk-tier.py scripts/f5-state.sh \
    scripts/merge-registry-resolve.py "$T/repo/scripts/"
  mkdir -p "$T/repo/scripts/lib"; cp scripts/lib/path-contain.sh scripts/lib/safe_rmtree.py "$T/repo/scripts/lib/"
  cp config/merge-sprint-policy.conf "$T/repo/config/merge-sprint-policy.conf"
  cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "pr list "*) exit 0 ;;
  *protection/required_status_checks*) printf 'contexts\tCI\n' ;;
  "label create "*) exit 0 ;;
  "label list "*) exit 0 ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$T/bin/gh"
  export PATH="$T/bin:$PATH"

  git init -q --bare "$T/origin.git"
  git -C "$T/repo" init -q -b main
  git -C "$T/repo" add -A
  git -C "$T/repo" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m fixture
  git -C "$T/repo" remote add origin "$T/origin.git"
  git -C "$T/repo" push -q origin main
  git -C "$T/repo" fetch -q origin

  git init -q --bare "$T/attacker.git"
  git init -q -b main "$T/attacker"
  echo attacker > "$T/attacker/policy-source"
  git -C "$T/attacker" add -A
  git -C "$T/attacker" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m attacker
  git -C "$T/attacker" remote add origin "$T/attacker.git"
  git -C "$T/attacker" push -q origin main
}

plan() { run bash "$SCRIPT" plan; [ "$status" -eq 0 ] || { echo "$output"; return 1; }; }

manifest_value() {
  python3 - "$MERGE_SPRINT_HOME/manifest.json" "$1" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))[sys.argv[2]])
PY
}

@test "P1 reproducido: un .conf y su JSON propios no activan delegación" {
  run python3 tests/fixtures/merge-sprint-delegation-receipt.py "$T/attacker" grant
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  cp "$T/attacker/config.json" "$T/repo/config/merge-sprint-approval-policy.json"
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\ndelegation_policy_sha256=%s\n' \
    "$(sha256sum "$T/repo/config/merge-sprint-approval-policy.json" | cut -d' ' -f1)" > "$T/attacker.conf"
  run env MERGE_SPRINT_POLICY="$T/attacker.conf" bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value delegation_policy_sha256)" = "" ]
  run python3 -c 'import json,sys; assert "delegation" not in json.load(open(sys.argv[1]))' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
}

@test "MERGE_SPRINT_POLICY aislada no cambia el digest fijado" {
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\ndelegation_policy_sha256=%064d\n' 0 > "$T/attacker.conf"
  run env MERGE_SPRINT_POLICY="$T/attacker.conf" bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value delegation_policy_sha256)" = "" ]
}

@test "MERGE_SPRINT_APPROVAL_POLICY no redirige el verificador a JSON propio" {
  printf '{"fake":"delegation"}\n' > "$T/attacker.json"
  run env MERGE_SPRINT_APPROVAL_POLICY="$T/attacker.json" bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value delegation_policy_sha256)" = "" ]
  run python3 -c 'import json,sys; assert "delegation" not in json.load(open(sys.argv[1]))' "$MERGE_SPRINT_HOME/manifest.json"
  [ "$status" -eq 0 ]
}

@test "MERGE_SPRINT_GIT_ROOT no redirige git show, fetch ni el commit congelado" {
  run env MERGE_SPRINT_GIT_ROOT="$T/attacker" bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value main_commit)" = "$(git -C "$T/repo" rev-parse origin/main)" ]
}

@test "MERGE_SPRINT_REPO no cambia el destino fijado en el manifiesto" {
  run env MERGE_SPRINT_REPO=attacker/target bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value repo)" = "gonzalezpazmonica/savia" ]
}

@test "MERGE_SPRINT_BASE no cambia la rama de autoridad fijada en el manifiesto" {
  run env MERGE_SPRINT_BASE=attacker bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value base)" = main ]
}

@test "MERGE_SPRINT_ORCHESTRATOR no cambia los ids internos fijados" {
  printf 'VERDICT: APPROVE pr=1 sha=%040d role=correctness tier=2 reviewer=savia-orchestrator author=impl-agent p0=0 p1=0 p2=0 p2_blocking=0\n' 0 > "$T/review.md"
  run env MERGE_SPRINT_ORCHESTRATOR=attacker bash "$SCRIPT" review-register 1 "$T/review.md"
  [ "$status" -eq 3 ]
  [[ "$output" == *"revisor no independiente"* ]]
}

@test "MERGE_SPRINT_EXTERNAL_BIN no selecciona ni ejecuta un binario del entorno" {
  printf '#!/usr/bin/env bash\ntouch %q\n' "$T/attacker-ran" > "$T/bin/attacker"
  chmod +x "$T/bin/attacker"
  run env MERGE_SPRINT_EXTERNAL_BIN="$T/bin/attacker" bash "$SCRIPT" external-review 1
  [ "$status" -eq 3 ]
  [[ "$output" == *"MERGE_SPRINT_EXTERNAL_BIN requiere MERGE_SPRINT_TEST_MODE=1"* ]]
  [ ! -e "$T/attacker-ran" ]
}

@test "MERGE_SPRINT_QUEUE no activa el modo cola por entorno" {
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  local digest
  digest=$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)
  run bash "$SCRIPT" grant "$digest"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  run env MERGE_SPRINT_QUEUE=1 bash "$SCRIPT" run
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  grep -q '"event":"RUN".*"mode":"serie"' "$MERGE_SPRINT_HOME/ledger.jsonl"
}

@test "MERGE_SPRINT_RESYNC no desactiva la resincronización por entorno" {
  run env MERGE_SPRINT_RESYNC=0 bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value base)" = main ]
}

@test "MERGE_SPRINT_JUDGE_MIN no reduce el umbral firmado en el manifiesto" {
  run env MERGE_SPRINT_JUDGE_MIN=0 bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [ "$(manifest_value judge_min)" = 60 ]
}

@test "MERGE_SPRINT_HOME fuera de TMPDIR falla cerrado antes de crear estado" {
  run env MERGE_SPRINT_HOME="$HOME/.savia/merge-sprint" bash "$SCRIPT" status
  [ "$status" -eq 3 ]
  [[ "$output" == *"MERGE_SPRINT_HOME temporal explícito"* ]]
}

@test "run rechaza un digest de política de origin/main cambiado desde planificar" {
  run bash "$SCRIPT" plan
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  local digest
  digest=$(sha256sum < "$MERGE_SPRINT_HOME/manifest.json" | cut -d' ' -f1)
  run bash "$SCRIPT" grant "$digest"
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  sed -i 's/delegation_policy_sha256=$/delegation_policy_sha256=0000000000000000000000000000000000000000000000000000000000000000/' "$T/repo/config/merge-sprint-policy.conf"
  git -C "$T/repo" add config/merge-sprint-policy.conf
  git -C "$T/repo" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m policy-change
  git -C "$T/repo" push -q origin main
  run bash "$SCRIPT" run
  [ "$status" -eq 3 ]
  [[ "$output" == *"política de delegación de origin/main cambió desde planificar"* ]]
  [ ! -e "$T/fake/merged" ]
}
