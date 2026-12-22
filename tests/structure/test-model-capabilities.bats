#!/usr/bin/env bats
# Tests for Era 100 — Context Window Adaptive per Model

setup() {
  cd "$BATS_TEST_DIRNAME/../.." || exit 1
  ROOT="$PWD"
  TMPDIR=$(mktemp -d)
}

teardown() {
  rm -rf "$TMPDIR"
}

@test "config/model-capabilities.yaml exists" {
  [ -f "$ROOT/config/model-capabilities.yaml" ]
}

@test "model-capabilities.yaml is valid YAML (basic structure)" {
  run grep -c "^models:" "$ROOT/config/model-capabilities.yaml"
  [ "$output" = "1" ]
  run grep -c "^default:" "$ROOT/config/model-capabilities.yaml"
  [ "$output" = "1" ]
}

@test "model-capabilities.yaml contains opus, sonnet, haiku" {
  grep -q "claude-opus-4-7:" "$ROOT/config/model-capabilities.yaml"
  grep -q "claude-opus-4-6:" "$ROOT/config/model-capabilities.yaml"
  grep -q "claude-sonnet-4-6:" "$ROOT/config/model-capabilities.yaml"
  grep -q "claude-haiku-4-5-20251001:" "$ROOT/config/model-capabilities.yaml"
}

@test "model-capability-resolver.sh exists and is executable" {
  [ -x "$ROOT/scripts/model-capability-resolver.sh" ]
}

@test "resolver outputs correct vars for opus (1M, max)" {
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model claude-opus-4-7"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW=1000000"
  echo "$output" | grep -q "SAVIA_MODEL_TIER=max"
  echo "$output" | grep -q "SAVIA_COMPACT_THRESHOLD=70"
  echo "$output" | grep -q "SAVIA_SUPPORTS_THINKING=true"
}

@test "resolver outputs correct vars for haiku (200K, fast)" {
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model claude-haiku-4-5-20251001"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW=200000"
  echo "$output" | grep -q "SAVIA_MODEL_TIER=fast"
  echo "$output" | grep -q "SAVIA_COMPACT_THRESHOLD=45"
  echo "$output" | grep -q "SAVIA_SUPPORTS_THINKING=false"
}

@test "resolver outputs correct vars for sonnet (1M, high)" {
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model claude-sonnet-4-6"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW=1000000"
  echo "$output" | grep -q "SAVIA_MODEL_TIER=high"
  echo "$output" | grep -q "SAVIA_COMPACT_THRESHOLD=65"
}

@test "resolver reports unknown (no invented defaults) for an unknown model" {
  # Contract since 0c7cd9d1: a plausible default window is not evidence of a
  # model capability; unknown models resolve to unknown/0, never 128000.
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model unknown-model-xyz"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW=0"
  echo "$output" | grep -q "SAVIA_MODEL_TIER=unknown"
  echo "$output" | grep -q "SAVIA_MODEL_METADATA_STATUS=unknown"
  ! echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW=128000"
}

# claude-<id>:tier:umbral. Límites leídos en modelUsage de `claude -p` (2026-12-21).
@test "resolver resolves the 5.x models with 1M window and their family tier" {
  for spec in claude-opus-5-6:max:70 claude-sonnet-5-6:high:65 \
    claude-haiku-5-5:fast:45 claude-fable-5-2:heavy:70; do
    IFS=: read -r m tier pct <<< "$spec"
    run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model $m"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SAVIA_CONTEXT_WINDOW=1000000"* ]]
    [[ "$output" == *"SAVIA_MODEL_TIER=$tier"* ]]
    [[ "$output" == *"SAVIA_COMPACT_THRESHOLD=$pct"* ]]
    [[ "$output" == *"SAVIA_SUPPORTS_THINKING=true"* ]]
    [[ "$output" == *"SAVIA_MODEL_METADATA_STATUS=verified"* ]]
  done
}

@test "adaptive-strategy-selector.sh exists and is executable" {
  [ -x "$ROOT/scripts/adaptive-strategy-selector.sh" ]
}

@test "strategy selector returns valid JSON for tier max" {
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh max"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "import json,sys; json.load(sys.stdin)"
  echo "$output" | grep -q '"agent_budget":5000'
  echo "$output" | grep -q '"load_full_sprint":true'
}

@test "strategy selector returns valid JSON for tier high" {
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh high"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "import json,sys; json.load(sys.stdin)"
  echo "$output" | grep -q '"agent_budget":3000'
}

@test "strategy selector returns valid JSON for tier fast" {
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh fast"
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c "import json,sys; json.load(sys.stdin)"
  echo "$output" | grep -q '"agent_budget":1000'
}

@test "strategy selector fails gracefully for unknown tier" {
  [[ -n "${CI:-}" ]] && skip "needs model-capability-resolver"
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh banana 2>&1"
  [ "$status" -eq 1 ]
  echo "$output" | grep -qi "unknown tier"
}

# ── Negative cases ──

@test "resolver handles empty model flag" {
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model ''"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "SAVIA_CONTEXT_WINDOW="
}

@test "strategy selector fails with no arguments" {
  [[ -n "${CI:-}" ]] && skip "needs model-capability-resolver"
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh 2>&1"
  [ "$status" -ne 0 ]
}

# ── Edge case ──

@test "model-capabilities.yaml has context_window for each model" {
  run bash -c "grep -c 'context_window:' $ROOT/config/model-capabilities.yaml"
  [ "$output" -ge 3 ]
}

# ── Spec/doc reference ──

@test "capabilities config aligns with pm-config model constants" {
  # Ref: pm-config.md — CLAUDE_MODEL_AGENT, CLAUDE_MODEL_MID, CLAUDE_MODEL_FAST
  grep -q "claude-opus" "$ROOT/config/model-capabilities.yaml"
  grep -q "claude-sonnet" "$ROOT/config/model-capabilities.yaml"
  grep -q "claude-haiku" "$ROOT/config/model-capabilities.yaml"
}

# ── Safety verification ──

@test "model-capability-resolver.sh has set -uo pipefail safety" {
  grep -q "set -[euo]*o pipefail" "$ROOT/scripts/model-capability-resolver.sh"
}

# ── Additional coverage ──

@test "resolver outputs SAVIA_DETECTED_MODEL for all models" {
  for m in claude-opus-4-7 claude-opus-4-6 claude-sonnet-4-6 claude-haiku-4-5-20251001; do
    run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model $m"
    [[ "$output" == *"SAVIA_DETECTED_MODEL="* ]]
  done
}

@test "strategy selector JSON has autocompact_pct field" {
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh max"
  echo "$output" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'autocompact_pct' in d"
}

@test "resolver handles null model string" {
  run bash -c "echo '' | $ROOT/scripts/model-capability-resolver.sh --model ''"
  [ "$status" -eq 0 ]
}

@test "strategy selector handles nonexistent tier" {
  run bash -c "echo '' | $ROOT/scripts/adaptive-strategy-selector.sh nonexistent 2>&1"
  [ "$status" -eq 1 ]
}
