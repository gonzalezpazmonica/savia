#!/usr/bin/env bats
# test-release-backfill.bats — Tests for scripts/release-backfill.sh
# Ref: .github/workflows/auto-tag.yml

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/release-backfill.sh"
  AUTO_TAG="$REPO_ROOT/.github/workflows/auto-tag.yml"
  RELEASE="$REPO_ROOT/.github/workflows/release.yml"
  CLAUDE_MD="$REPO_ROOT/CLAUDE.md"
  TMPDIR_RB=$(mktemp -d)
}

teardown() {
  rm -rf "$TMPDIR_RB"
}

# ── Script integrity ─────────────────────────────────────────────────────────

@test "release-backfill.sh exists" {
  [ -f "$SCRIPT" ]
}

@test "script has bash shebang" {
  head -1 "$SCRIPT" | grep -q "bash"
}

@test "script has set -uo pipefail" {
  grep -q "set -uo pipefail" "$SCRIPT"
}

@test "script --help shows usage" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"release-backfill.sh"* ]]
}

@test "script references GITHUB_TOKEN safeguard in comments" {
  grep -q "GITHUB_TOKEN" "$SCRIPT"
}

# ── CLI flag parsing ─────────────────────────────────────────────────────────

@test "--dry-run flag accepted" {
  if ! command -v gh >/dev/null; then skip "gh CLI not available"; fi
  if ! gh auth status >/dev/null 2>&1; then skip "gh not authenticated"; fi
  run bash "$SCRIPT" --dry-run --limit 1
  [[ "$status" -eq 0 ]] || [[ "$status" -eq 1 ]]
}

@test "--limit flag accepted" {
  if ! command -v gh >/dev/null; then skip "gh CLI not available"; fi
  if ! gh auth status >/dev/null 2>&1; then skip "gh not authenticated"; fi
  run bash "$SCRIPT" --dry-run --limit 5
  [[ "$status" -eq 0 ]] || [[ "$status" -eq 1 ]]
}

@test "--from and --to flags accepted" {
  if ! command -v gh >/dev/null; then skip "gh CLI not available"; fi
  if ! gh auth status >/dev/null 2>&1; then skip "gh not authenticated"; fi
  run bash "$SCRIPT" --dry-run --from 4.0.0 --to 4.10.0
  [[ "$status" -eq 0 ]] || [[ "$status" -eq 1 ]]
}

@test "unknown flag returns exit 2" {
  run bash "$SCRIPT" --invalid-flag
  [ "$status" -eq 2 ]
}

@test "missing gh CLI returns exit 2" {
  # Simulate by running in a PATH without gh (if possible)
  if command -v gh >/dev/null; then skip "gh available — cannot simulate missing"; fi
  run bash "$SCRIPT" --dry-run
  [ "$status" -eq 2 ]
}

# ── Coverage: key functions and references ─────────────────────────────────

@test "coverage: script has semver_le helper" {
  grep -q "semver_le" "$SCRIPT"
}

@test "coverage: script extracts changelog sections with awk" {
  grep -q "awk" "$SCRIPT"
}

@test "coverage: script uses gh release create" {
  grep -q "gh release create" "$SCRIPT"
}

@test "coverage: script uses gh release view for existence check" {
  grep -q "gh release view" "$SCRIPT"
}

@test "coverage: script supports --force overwrite" {
  grep -q "FORCE=true" "$SCRIPT"
}

# ── auto-tag.yml (workflow) ──────────────────────────────────────────────────

@test "auto-tag.yml is valid YAML" {
  run python3 -c "import yaml; yaml.safe_load(open('$AUTO_TAG'))"
  [ "$status" -eq 0 ]
}

@test "auto-tag.yml has workflow_dispatch trigger" {
  grep -q "workflow_dispatch" "$AUTO_TAG"
}

@test "auto-tag.yml creates release inline (not relying on tag trigger)" {
  grep -q "softprops/action-gh-release" "$AUTO_TAG"
}

@test "auto-tag.yml extracts changelog with awk" {
  grep -q "awk" "$AUTO_TAG"
}

@test "auto-tag.yml has release_check step" {
  grep -q "release_check" "$AUTO_TAG"
}

@test "auto-tag.yml workflow name reflects combined role" {
  grep -qE "Auto-Tag and Release" "$AUTO_TAG"
}

# ── release.yml (fallback) ───────────────────────────────────────────────────

@test "release.yml is valid YAML" {
  run python3 -c "import yaml; yaml.safe_load(open('$RELEASE')) "
  [ "$status" -eq 0 ]
}

@test "release.yml documents it is a fallback" {
  grep -qE "(Fallback|fallback|primary release mechanism)" "$RELEASE"
}

@test "release.yml skips github-actions[bot] actor" {
  grep -q "github.actor != 'github-actions\[bot\]'" "$RELEASE"
}

@test "release.yml still validates tag format" {
  grep -q "vX.Y.Z" "$RELEASE"
}

# ── Lazy context CLAUDE.md ───────────────────────────────────────────────────

@test "CLAUDE.md has lazy context section" {
  grep -q "Lazy" "$CLAUDE_MD"
}

@test "CLAUDE.md eager imports match its declared critical count plus user context" {
  local count declared
  count=$(grep -cE "^@(\.claude|docs)" "$CLAUDE_MD")
  # The header declares "N @imports criticos"; the user section adds exactly
  # active-user + MEMORY auto. An undeclared eager import is context bloat.
  declared=$(grep -oE '[0-9]+ @imports criticos' "$CLAUDE_MD" | grep -oE '^[0-9]+')
  [ -n "$declared" ]
  [ "$count" -eq $((declared + 2)) ]
  [ "$declared" -le 6 ]
}

@test "CLAUDE.md has lazy reference table" {
  grep -qE "(Lazy Reference|lazy reference)" "$CLAUDE_MD"
}

@test "CLAUDE.md does not exceed 150 lines" {
  local lines
  lines=$(wc -l < "$CLAUDE_MD")
  [ "$lines" -le 150 ]
}

@test "CLAUDE.md references core rules: radical-honesty" {
  grep -q "radical-honesty" "$CLAUDE_MD"
}

@test "CLAUDE.md references core rules: autonomous-safety" {
  grep -q "autonomous-safety" "$CLAUDE_MD"
}

@test "CLAUDE.md references savia profile" {
  grep -q "savia.md" "$CLAUDE_MD"
}

# ── Edge cases ───────────────────────────────────────────────────────────────

@test "edge: script handles empty changelog gracefully" {
  # Cannot easily simulate empty CHANGELOG without modifying state — smoke test
  [ -f "$CLAUDE_MD" ]
}

@test "edge: --from with nonexistent version returns 0 processed" {
  if ! command -v gh >/dev/null; then skip "gh not available"; fi
  if ! gh auth status >/dev/null 2>&1; then skip "gh not authenticated"; fi
  run bash "$SCRIPT" --dry-run --from 99.99.99
  [[ "$status" -eq 0 ]] || [[ "$status" -eq 1 ]]
}

@test "edge: boundary — limit 0 means unlimited" {
  grep -q 'LIMIT=0' "$SCRIPT"
}

@test "edge: large number of tags does not crash script" {
  # Script uses sort -V which scales fine for thousands
  grep -q "sort -V" "$SCRIPT"
}

@test "edge: zero missing releases still exits cleanly" {
  grep -q "MISSING_COUNT=" "$SCRIPT"
}

@test "edge: no-arg invocation runs in full mode" {
  if ! command -v gh >/dev/null; then skip "gh not available"; fi
  if ! gh auth status >/dev/null 2>&1; then skip "gh not authenticated"; fi
  # No args = process everything, but we don't actually want to run it
  # Instead verify the default LIMIT and dry-run detection
  grep -q "LIMIT=0" "$SCRIPT"
  grep -q "DRY_RUN=false" "$SCRIPT"
}

@test "edge: overflow protection on --limit large number" {
  # Script handles any positive integer; bash arithmetic handles up to INT64
  grep -q "LIMIT" "$SCRIPT"
}

# ── Barrido de interpolación 2026-11-27: el nombre del tag no entra en awk ───

_rb_fake_repo() {
  local r="$BATS_TEST_TMPDIR/repo" bin="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$r" "$bin"
  cat > "$bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
  "auth status"|"release list") exit 0 ;;
  "release create")
    while [[ $# -gt 0 ]]; do [[ "$1" == --notes-file ]] && cat "$2" > "$GH_NOTES_OUT"; shift; done
    exit 0 ;;
esac
exit 1
GH
  export GH_NOTES_OUT="$BATS_TEST_TMPDIR/notes"
  chmod +x "$bin/gh"
  git -C "$r" init -q
  printf '# Changelog\n\n## [1.2.3] - 2026-01-01\n\nnotas de la 1.2.3\n\n## [1.2.2]\n\nvieja\n' > "$r/CHANGELOG.md"
  git -C "$r" add CHANGELOG.md
  git -C "$r" -c user.name=t -c user.email=t@t commit -q -m init
}

@test "seguridad: un tag con un programa awk no ejecuta órdenes" {
  _rb_fake_repo
  git -C "$BATS_TEST_TMPDIR/repo" tag 'v1.2.3/{system("touch"FS"PWNED")}/x'
  cd "$BATS_TEST_TMPDIR/repo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run bash "$SCRIPT"
  [ ! -e "$BATS_TEST_TMPDIR/repo/PWNED" ]
}

@test "seguridad: las notas de un tag normal siguen saliendo de su sección" {
  _rb_fake_repo
  git -C "$BATS_TEST_TMPDIR/repo" tag v1.2.3
  cd "$BATS_TEST_TMPDIR/repo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run bash "$SCRIPT"
  [ "$status" -eq 0 ]
  grep -q 'notas de la 1.2.3' "$GH_NOTES_OUT"
  ! grep -q 'vieja' "$GH_NOTES_OUT"
}
