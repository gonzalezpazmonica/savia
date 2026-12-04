#!/usr/bin/env bats

SCRIPT="${MERGE_SPRINT_SCRIPT:-scripts/merge-sprint.sh}"
RISK_TIER="${RISK_TIER_SCRIPT:-scripts/risk-tier.py}"

setup() {
  T="$(mktemp -d)"
  export MERGE_SPRINT_HOME="$T/state" MERGE_SPRINT_POLICY="$T/policy" REPO=owner/repo
  printf 'allowed_tiers=1,2,3,4\nttl_hours=12\nmax_merges=40\nmax_prs=50\n' > "$MERGE_SPRINT_POLICY"
  mkdir -p "$T/bin"
  cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *'pr view 7 '* ) printf '{"author":{"login":"author"},"headRefOid":"%s"}\n' "${HEAD_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" ;;
  *'pulls/7/files'*) printf 'modified\tsrc/file.py\t\n' ;;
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

@test "acepta APPROVE de persona distinta y ligada al SHA exacto con CI verde" {
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 0 ]
}

@test "rechaza revisión de Claude aunque venga en la API de reviews" {
  export REVIEWER=claude-review USER_TYPE=Bot
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "rechaza aprobación ligada a otro SHA" {
  export REVIEW_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "cualquier cabeza nueva requiere OK ligado al nuevo SHA" {
  export HEAD_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
  [[ "$output" == *"sin OK externo válido"* ]]
}

@test "rechaza P2 bloqueante registrado como revisión ordinaria" {
  printf 'VERDICT: APPROVE pr=7 sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa role=correctness tier=4 reviewer=reviewer author=author p0=0 p1=0 p2=1 p2_blocking=1\n' > "$T/review.md"
  run bash "$SCRIPT" review-register 7 "$T/review.md"
  [ "$status" -eq 0 ]
  grep -q '"verdict":"HOLD"' "$MERGE_SPRINT_HOME/reviews.jsonl"
}

@test "rechaza una PR que toca una ruta del núcleo" {
  sed -i 's|src/file.py|scripts/merge-sprint.sh|' "$T/bin/gh"
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 3 ]
}

@test "registro externo ilegible falla cerrado" {
  mkdir -p "$MERGE_SPRINT_HOME"
  printf 'not-json\n' > "$MERGE_SPRINT_HOME/external.jsonl"
  run bash "$SCRIPT" external-check 7 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  [ "$status" -eq 4 ]
}

@test "rechaza revisión humana si cualquier check-run no termina en success" {
  export CI_CONCLUSION=neutral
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
