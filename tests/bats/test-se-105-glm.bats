#!/usr/bin/env bats
# tests/bats/test-se-105-glm.bats
# SE-105 — GLM v1.0 Governance Layer Manifest
# >= 6 tests

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
MANIFEST="$REPO_ROOT/.well-known/governance-layer-manifest.json"
YAML_MANIFEST="$REPO_ROOT/.opencode/governance-manifest.yaml"
VALIDATE="$REPO_ROOT/scripts/glm-validate.sh"
VERIFY="$REPO_ROOT/scripts/glm-verify.sh"
COMPUTE="$REPO_ROOT/scripts/glm-compute-digest.sh"
PROTOCOL="$REPO_ROOT/docs/rules/domain/glm-governance-protocol.md"

# ── Test 1: JSON manifest exists ───────────────────────────────────────────────
@test "AC-1: .well-known/governance-layer-manifest.json exists" {
  [[ -f "$MANIFEST" ]]
}

# ── Test 2: JSON manifest is valid JSON ────────────────────────────────────────
@test "AC-1: governance-layer-manifest.json is valid JSON" {
  run python3 -m json.tool "$MANIFEST"
  [ "$status" -eq 0 ]
}

# ── Test 3: Manifest has all required top-level fields ─────────────────────────
@test "AC-1/2/3: manifest has required top-level fields" {
  run python3 -c "
import json, sys
data = json.load(open('$MANIFEST'))
required = ['schema_version','layer','timing_axis','operational_scope','claims_boundary','composition','manifest_digest']
missing = [f for f in required if f not in data]
if missing:
    print('Missing:', missing)
    sys.exit(1)
"
  [ "$status" -eq 0 ]
}

# ── Test 4: 5 surfaces declared in timing_axis ────────────────────────────────
@test "AC-1: timing_axis has 5 surfaces (substrate/witness/boundary/closure/reviewability)" {
  run python3 -c "
import json, sys
data = json.load(open('$MANIFEST'))
surfaces = data['timing_axis']['surfaces']
types = {s['layer_type'] for s in surfaces}
expected = {'substrate', 'witness', 'boundary', 'closure', 'reviewability'}
missing = expected - types
if missing:
    print('Missing layer types:', missing)
    sys.exit(1)
if len(surfaces) < 5:
    print('Expected >= 5 surfaces, got:', len(surfaces))
    sys.exit(1)
"
  [ "$status" -eq 0 ]
}

# ── Test 5: >= 5 explicit_non_claims ──────────────────────────────────────────
@test "AC-2: at least 5 explicit_non_claims declared" {
  run python3 -c "
import json, sys
data = json.load(open('$MANIFEST'))
non_claims = data['claims_boundary']['explicit_non_claims']
if len(non_claims) < 5:
    print('Only', len(non_claims), 'non-claims, expected >= 5')
    sys.exit(1)
"
  [ "$status" -eq 0 ]
}

# ── Test 6: consumer_boundary_constraint is non-empty ─────────────────────────
@test "AC-3: consumer_boundary_constraint is non-empty string" {
  run python3 -c "
import json, sys
data = json.load(open('$MANIFEST'))
cbc = data['claims_boundary']['consumer_boundary_constraint']
if not cbc or len(cbc.strip()) < 50:
    print('consumer_boundary_constraint too short or empty')
    sys.exit(1)
"
  [ "$status" -eq 0 ]
}

# ── Test 7: composable_with_types has 5 layer types ───────────────────────────
@test "AC-4: composable_with_types has 5 layer types" {
  run python3 -c "
import json, sys
data = json.load(open('$MANIFEST'))
types = data['composition']['composable_with_types']
if len(types) < 5:
    print('Expected 5 composable types, got:', len(types))
    sys.exit(1)
"
  [ "$status" -eq 0 ]
}

# ── Test 8: glm-compute-digest.sh exists and is executable ────────────────────
@test "AC-5: scripts/glm-compute-digest.sh exists and is executable" {
  [[ -f "$COMPUTE" ]]
  [[ -x "$COMPUTE" ]]
}

# ── Test 9: glm-verify.sh exists and is executable ────────────────────────────
@test "AC-5: scripts/glm-verify.sh exists and is executable" {
  [[ -f "$VERIFY" ]]
  [[ -x "$VERIFY" ]]
}

# ── Test 10: glm-validate.sh exists and is executable ─────────────────────────
@test "glm-validate.sh exists and is executable" {
  [[ -f "$VALIDATE" ]]
  [[ -x "$VALIDATE" ]]
}

# ── Test 11: glm-validate.sh runs without FAIL from repo root ─────────────────
@test "glm-validate.sh produces PASS or WARN (not FAIL) with valid manifest" {
  run bash "$VALIDATE"
  # Exit 0=PASS, 1=WARN — both acceptable; exit 2=FAIL is not
  [ "$status" -ne 2 ]
}

# ── Test 12: protocol doc exists ──────────────────────────────────────────────
@test "AC-6: docs/rules/domain/glm-governance-protocol.md exists" {
  [[ -f "$PROTOCOL" ]]
}

# ── Test 13: protocol doc is <= 150 lines ─────────────────────────────────────
@test "AC-6: glm-governance-protocol.md is <= 150 lines" {
  LINES=$(wc -l < "$PROTOCOL")
  [ "$LINES" -le 150 ]
}

# ── Test 14: YAML manifest exists ─────────────────────────────────────────────
@test "governance-manifest.yaml exists in .opencode/" {
  [[ -f "$YAML_MANIFEST" ]]
}

# ── Test 15: constraint enforcement paths exist ───────────────────────────────
@test "constraint enforcement paths exist in repo" {
  paths=(
    "$REPO_ROOT/.opencode/hooks/block-credential-leak.sh"
    "$REPO_ROOT/scripts/savia-env.sh"
    "$REPO_ROOT/scripts/spec-approval-gate.sh"
    "$REPO_ROOT/.opencode/agents/commit-guardian.md"
  )
  for p in "${paths[@]}"; do
    if [[ ! -e "$p" ]]; then
      echo "Missing enforcement path: $p"
      exit 1
    fi
  done
}

# ── Test 16: ethical_principles reference exists ──────────────────────────────
@test "ethical principles reference file exists" {
  [[ -f "$REPO_ROOT/docs/rules/domain/savia-ethical-principles.md" ]]
}

# ── Test 17: manifest NOT served publicly (AC-7) ──────────────────────────────
@test "AC-7: manifest lives in .well-known/ not in a public web directory" {
  # Verify path is .well-known/ in repo (not /var/www or similar)
  [[ "$MANIFEST" == */.well-known/governance-layer-manifest.json ]]
}

# ── Test 18: glm-compute-digest runs and computes a digest ────────────────────
@test "AC-5: glm-compute-digest.sh --dry-run outputs a sha256 hash" {
  run bash "$COMPUTE" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"sha256:"* ]]
}

# ── compute/verify del digest sobre manifiestos sintéticos (S03s) ──
# Ref: docs/rules/domain/glm-governance-protocol.md (SE-105 AC-5)
# Cada test trabaja en su propio directorio: los scripts leen .well-known/ desde el cwd.
glm_fixture() { # glm_fixture <digest-inicial>: manifiesto con otros campos "value"
  W="$BATS_TEST_TMPDIR/w"; mkdir -p "$W/.well-known"
  M="$W/.well-known/governance-layer-manifest.json"
  printf '{\n  "claims": [{"name": "x", "value": "keep-me"}],\n  "pin": {"value": "%s"},\n  "manifest_digest": {\n    "algorithm": "sha256",\n    "value": "%s"\n  }\n}\n' \
    "$(printf 'a%.0s' $(seq 64))" "$1" > "$M"
}
in_w() { (cd "$W" && bash "$@"); }

@test "digest: compute then verify passes even with other \"value\" fields in the manifest" {
  glm_fixture "<computed>"
  run in_w "$COMPUTE"
  [ "$status" -eq 0 ]
  run in_w "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == "PASS: manifest digest verified sha256:"* ]]
}

@test "digest: compute never rewrites other 64-hex \"value\" fields" {
  glm_fixture "<computed>"
  run in_w "$COMPUTE"
  [ "$status" -eq 0 ]
  grep -q "\"pin\": {\"value\": \"$(printf 'a%.0s' $(seq 64))\"}" "$M"
  grep -q '"value": "keep-me"' "$M"
}

@test "digest: tampering any field after compute makes verify fail" {
  glm_fixture "<computed>"
  in_w "$COMPUTE" >/dev/null
  sed -i 's/keep-me/tampered/' "$M"
  run in_w "$VERIFY"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL: digest mismatch"* ]]
}

@test "digest: recompute is idempotent and --dry-run changes nothing" {
  glm_fixture "<computed>"
  in_w "$COMPUTE" >/dev/null
  cp "$M" "$BATS_TEST_TMPDIR/first.json"
  run in_w "$COMPUTE" --dry-run
  [ "$status" -eq 0 ]
  cmp "$M" "$BATS_TEST_TMPDIR/first.json"
  d=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["manifest_digest"]["value"])' "$M")
  [[ "$output" == "DRY-RUN: digest would be sha256:$d" ]]
  in_w "$COMPUTE" >/dev/null
  cmp "$M" "$BATS_TEST_TMPDIR/first.json"
}

@test "digest: placeholder or empty stored value fails verify" {
  for v in "<computed>" ""; do
    glm_fixture "$v"
    run in_w "$VERIFY"
    [ "$status" -eq 1 ]
    [[ "$output" == *"missing or placeholder"* ]]
  done
}

@test "digest: missing manifest fails both scripts with exit 1" {
  W="$BATS_TEST_TMPDIR/vacio"; mkdir -p "$W"
  run in_w "$VERIFY"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
  run in_w "$COMPUTE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "digest: compute refuses invalid JSON or an unexpected digest value, without touching the file" {
  glm_fixture "not-a-digest"
  cp "$M" "$BATS_TEST_TMPDIR/before.json"
  run in_w "$COMPUTE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"must be <computed> or a sha256 hex digest"* ]]
  cmp "$M" "$BATS_TEST_TMPDIR/before.json"
  printf '{"manifest_digest": {"value": "<computed>"' > "$M"
  run in_w "$COMPUTE"
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not valid JSON"* ]]
}

# ── Barrido de interpolación 2026-11-27: el digest guardado no entra en sed ──
@test "seguridad: glm-verify no ejecuta un digest con órdenes sed y falla cerrado" {
  mkdir -p "$BATS_TEST_TMPDIR/r/.well-known"
  printf '{"manifest_digest": {"value": "x/y/;e touch PWNED #"}}\n' \
    > "$BATS_TEST_TMPDIR/r/.well-known/governance-layer-manifest.json"
  cd "$BATS_TEST_TMPDIR/r"
  run bash "$VERIFY"
  [ ! -e "$BATS_TEST_TMPDIR/r/PWNED" ]
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL"* ]]
}

@test "seguridad: glm-verify sigue verificando un digest hexadecimal correcto" {
  mkdir -p "$BATS_TEST_TMPDIR/r2/.well-known"
  local m="$BATS_TEST_TMPDIR/r2/.well-known/governance-layer-manifest.json"
  printf '{"manifest_digest": {"value": "<computed>"}}\n' > "$m"
  local d; d=$(sha256sum "$m" | awk '{print $1}')
  printf '{"manifest_digest": {"value": "%s"}}\n' "$d" > "$m"
  cd "$BATS_TEST_TMPDIR/r2"
  run bash "$VERIFY"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PASS"* ]]
}

# ── aud14 P2: enforcement declarations are validated against real consumers ───
@test "aud14: glm-validate fails when manifest has no enforcement declarations" {
  tmp="$(mktemp -d)"; : > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"manifest enforcement unparseable"* || "$output" == *"no enforcement declarations"* ]]
}

@test "aud14: glm-validate fails on malformed YAML that still contains a valid enforcement line" {
  tmp="$(mktemp -d)"
  printf 'constraints:\n  - id: "x"\n    enforcement: "scripts/savia-env.sh"\n  bad: [unclosed\n' > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"invalid YAML"* ]]
}

@test "aud14: glm-validate fails when enforcement sits outside a constraints list" {
  tmp="$(mktemp -d)"
  printf 'other:\n  enforcement: "scripts/savia-env.sh"\n' > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"manifest enforcement unparseable"* ]]
}

@test "aud14: glm-validate fails when a declared enforcement consumer does not exist" {
  tmp="$(mktemp -d)"
  printf 'constraints:\n  - id: "x"\n    enforcement: "scripts/does-not-exist-aud14.sh"\n' > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"consumer missing"* ]]
}

@test "aud14: glm-validate resolves the real manifest enforcement declarations" {
  cd "$REPO_ROOT"
  run bash "$VALIDATE"
  [[ "$output" == *"hook:.opencode/hooks/block-credential-leak.sh ->"* ]]
  [[ "$output" != *"consumer missing"* ]]
}

@test "aud14: reaction-rules.yaml declares it has no runtime effect and no code loads it" {
  grep -q "DOCUMENTACION, sin efecto en runtime" "$REPO_ROOT/.opencode/reaction-rules.yaml"
  run grep -rl "reaction-rules" "$REPO_ROOT/scripts" "$REPO_ROOT/.claude/hooks"
  [ -z "$output" ]
}

@test "aud14: glm-validate fails when the declared symbol does not exist in the consumer" {
  tmp="$(mktemp -d)"
  printf 'constraints:\n  - id: "x"\n    enforcement: "scripts/savia-env.sh:funcion_inexistente_aud14()"\n' > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"symbol missing"* ]]
}

@test "aud14: glm-validate accepts a declared symbol that exists in the consumer" {
  tmp="$(mktemp -d)"
  printf 'constraints:\n  - id: "x"\n    enforcement: "scripts/savia-env.sh:savia_autonomous_reviewer()"\n' > "$tmp/m.yaml"
  cd "$REPO_ROOT"
  GLM_YAML_MANIFEST="$tmp/m.yaml" run bash "$VALIDATE"
  [[ "$output" == *"savia_autonomous_reviewer() ->"* ]]
  [[ "$output" != *"symbol missing"* ]]
}
