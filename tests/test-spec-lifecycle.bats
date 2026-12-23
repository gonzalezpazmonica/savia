#!/usr/bin/env bats
# Tests for spec-lifecycle.sh — SE-222 S1 spec status transitions + LOG.md
# Ref: SPEC SE-222, docs/propuestas/SE-222-okf-adoptable-patterns.md


# Firma de aprobación con una clave de prueba: el verificador solo acepta firmantes
# del origin/main del repo temporal con la copia del script (sin override por entorno).
sign_approval() {
  local spec="$1" id sha msg
  id="$(sed -n 's/^spec_id:[[:space:]]*//p' "$spec" | head -1)"
  sha="$(sha256sum "$spec" | cut -d' ' -f1)"
  msg="$(mktemp -p "$TMPDIR_SL")"
  printf 'savia-spec-approval\nspec_id=%s\nsha256=%s\n' "$id" "$sha" > "$msg"
  ssh-keygen -q -Y sign -f "$KEYDIR/k" -n "${SIGN_NS:-savia-spec-approval}" "$msg" >/dev/null 2>&1
  echo "$msg.sig"
}

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/spec-lifecycle.sh"
  TMPDIR_SL="$(mktemp -d "$BATS_TEST_TMPDIR/sl.XXXXXX")"

  # Isolate writes: override PROPUESTAS_DIR and LOG.md so tests don't
  # touch the real docs/propuestas/LOG.md.
  export PROPUESTAS_DIR_OVERRIDE="$TMPDIR_SL"
  export LOG_FILE_OVERRIDE="$TMPDIR_SL/LOG.md"

  cat > "$TMPDIR_SL/SE-TEST.md" <<'EOF'
---
spec_id: SE-9001
title: "Test spec"
status: PROPOSED
priority: P2
---
# Test spec body
EOF
  export TMPDIR_SL
  KEYDIR="$(mktemp -d "$BATS_TEST_TMPDIR/key.XXXXXX")"
  ssh-keygen -q -t ed25519 -N "" -f "$KEYDIR/k" >/dev/null
  printf 'operadora namespaces="savia-spec-approval" %s\n' "$(cut -d' ' -f1,2 "$KEYDIR/k.pub")" > "$KEYDIR/signers"
  # Copia del script en un repo temporal cuyo origin/main contiene los firmantes de prueba.
  FAKE="$KEYDIR/repo"; mkdir -p "$FAKE/scripts" "$FAKE/config"
  cp "$REPO_ROOT"/scripts/spec-lifecycle.sh "$REPO_ROOT"/scripts/planning-view.py "$FAKE/scripts/"
  cp "$KEYDIR/signers" "$FAKE/config/spec-approval-signers"
  publish_fake_main t0
  SCRIPT="$FAKE/scripts/spec-lifecycle.sh"
}

publish_fake_main() {
  git -C "$FAKE" init -q . && git -C "$FAKE" add -A
  git -C "$FAKE" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m "$1"
  git -C "$FAKE" update-ref refs/remotes/origin/main HEAD
}

teardown() {
  rm -rf "$TMPDIR_SL" "$KEYDIR"
}

# ── Usage / argument errors ────────────────────────────────────────────────

@test "no args exits 2" {
  run bash "$SCRIPT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"required"* ]] || [[ "$output" == *"Usage"* ]]
}

@test "--help shows usage exit 0" {
  run bash "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage"* ]]
  [[ "$output" == *"--status"* ]]
}

@test "unknown arg exits 2" {
  run bash "$SCRIPT" --bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown"* ]]
}

@test "missing --spec exits 2" {
  run bash "$SCRIPT" --status IMPLEMENTED
  [ "$status" -eq 2 ]
}

@test "missing --status exits 2" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md"
  [ "$status" -eq 2 ]
}

@test "script uses set -uo pipefail safety guard" {
  run grep -E 'set -uo pipefail' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "script is executable" {
  [ -x "$SCRIPT" ]
}

# ── Invalid inputs ─────────────────────────────────────────────────────────

@test "nonexistent spec exits 1" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/missing.md" --status IMPLEMENTED
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
}

@test "invalid status exits 1" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status BOGUS_STATUS
  [ "$status" -eq 1 ]
  [[ "$output" == *"not a canonical"* ]] || [[ "$output" == *"Valid"* ]]
}

# ── Function presence (script structure) ───────────────────────────────────

@test "is_canonical_status function exists" {
  run grep -E '^is_canonical_status\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "append_log_entry function exists" {
  run grep -E '^append_log_entry\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "update_status function exists" {
  run grep -E '^update_status\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "bootstrap_log function exists" {
  run grep -E '^bootstrap_log\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "get_field function exists" {
  run grep -E '^get_field\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "usage function exists" {
  run grep -E '^usage\(\)' "$SCRIPT"
  [ "$status" -eq 0 ]
}

# ── --dry-run mode ─────────────────────────────────────────────────────────

@test "--dry-run does not modify spec file" {
  local before_hash
  before_hash=$(sha256sum "$TMPDIR_SL/SE-TEST.md" | awk '{print $1}')
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status REJECTED --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"DRY-RUN"* ]]
  local after_hash
  after_hash=$(sha256sum "$TMPDIR_SL/SE-TEST.md" | awk '{print $1}')
  [ "$before_hash" = "$after_hash" ]
}

@test "--dry-run shows status transition" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status REJECTED --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"PROPOSED"* ]]
  [[ "$output" == *"REJECTED"* ]]
}

@test "--dry-run shows note in log entry" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status REJECTED --note "Test rationale" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Test rationale"* ]]
}

# ── Canonical status accepted ──────────────────────────────────────────────

@test "PROPOSED is canonical (dry-run)" {
  printf -- '---\nspec_id: SE-9020\nstatus: IDEA\n---\n' > "$TMPDIR_SL/SE-IDEA.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-IDEA.md" --status PROPOSED --dry-run
  [ "$status" -eq 0 ]
}

@test "APPROVED is canonical (dry-run)" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-TEST.md")" --dry-run
  [ "$status" -eq 0 ]
}

@test "IMPLEMENTED is canonical (dry-run)" {
  printf -- '---\nspec_id: SE-9021\nstatus: APPROVED\n---\n' > "$TMPDIR_SL/SE-APPR.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-APPR.md" --status IMPLEMENTED --dry-run
  [ "$status" -eq 0 ]
}

@test "REJECTED is canonical (dry-run)" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status REJECTED --dry-run
  [ "$status" -eq 0 ]
}

@test "SE-500: DISCARDED is no longer canonical (not a planning state, no LOG.d name for it)" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status DISCARDED
  [ "$status" -eq 1 ]
  [ ! -d "$TMPDIR_SL/LOG.d" ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

@test "SE-500: non SE-NNN spec id is rejected before touching the spec" {
  printf -- '---\nspec_id: SE-WORD\nstatus: PROPOSED\n---\n' > "$TMPDIR_SL/SE-WORD.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-WORD.md" --status APPROVED
  [ "$status" -eq 1 ]
  [[ "$output" == *"SE-NNN"* ]]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-WORD.md"
  [ ! -d "$TMPDIR_SL/LOG.d" ]
}

@test "lowercase status is not canonical" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status proposed
  [ "$status" -eq 1 ]
  [[ "$output" == *"canonical"* ]] || [[ "$output" == *"Valid"* ]]
}

# ── --bootstrap mode ───────────────────────────────────────────────────────

@test "--bootstrap with --dry-run does not write" {
  run bash "$SCRIPT" --bootstrap --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"DRY-RUN"* ]]
}

# ── Existing LOG.md preserves entries ──────────────────────────────────────

@test "real LOG.md exists in repo (S1 deliverable)" {
  [ -f "$REPO_ROOT/docs/propuestas/LOG.md" ]
}

@test "real LOG.md has header marker" {
  run grep -E '^# Specs Lifecycle Log' "$REPO_ROOT/docs/propuestas/LOG.md"
  [ "$status" -eq 0 ]
}

@test "real LOG.md is referenced by spec-lifecycle.sh path" {
  run grep -E 'LOG\.md' "$SCRIPT"
  [ "$status" -eq 0 ]
}

# ── Real spec transition smoke test (with isolated spec file) ──────────────

@test "real transition updates status: in spec frontmatter" {
  cat > "$TMPDIR_SL/SE-FULL.md" <<'EOF'
---
spec_id: SE-9002
title: "Full test"
status: PROPOSED
priority: P3
---
EOF
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-FULL.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-FULL.md")" --note "BATS smoke test"
  [ "$status" -eq 0 ]
  run grep -E '^status: APPROVED' "$TMPDIR_SL/SE-FULL.md"
  [ "$status" -eq 0 ]
}

@test "SE-500: real transition writes a LOG.d fragment and leaves LOG.md untouched" {
  printf -- '---\nspec_id: SE-9003\ntitle: "Log test"\nstatus: APPROVED\n---\n' > "$TMPDIR_SL/SE-LOG.md"
  printf '# Specs Lifecycle Log\n\n## 2026-01-01 SE-1 PROPOSED\n' > "$LOG_FILE_OVERRIDE"
  before=$(sha256sum "$LOG_FILE_OVERRIDE")
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-LOG.md" --status IMPLEMENTED --note "LOG smoke" --no-timeline
  [ "$status" -eq 0 ]
  frag="$TMPDIR_SL/LOG.d/SE-9003-IMPLEMENTED.md"
  [ -f "$frag" ]
  head -1 "$frag" | grep -Eq '^## [0-9]{4}-[0-9]{2}-[0-9]{2} SE-9003 IMPLEMENTED$'
  grep -q 'LOG smoke' "$frag"
  [ "$(grep -c '^#' "$frag")" -eq 1 ]
  [ "$(sha256sum "$LOG_FILE_OVERRIDE")" = "$before" ]
}

@test "SE-500: two transitions produce two independent fragments" {
  printf -- '---\nspec_id: SE-9004\nstatus: APPROVED\n---\n' > "$TMPDIR_SL/SE-FIRST.md"
  printf -- '---\nspec_id: SE-9005\nstatus: APPROVED\n---\n' > "$TMPDIR_SL/SE-SECOND.md"
  bash "$SCRIPT" --spec "$TMPDIR_SL/SE-FIRST.md" --status IMPLEMENTED --note "First" --no-timeline
  bash "$SCRIPT" --spec "$TMPDIR_SL/SE-SECOND.md" --status IMPLEMENTED --note "Second" --no-timeline
  [ -f "$TMPDIR_SL/LOG.d/SE-9004-IMPLEMENTED.md" ]
  [ -f "$TMPDIR_SL/LOG.d/SE-9005-IMPLEMENTED.md" ]
  [ ! -f "$LOG_FILE_OVERRIDE" ]
}

@test "--bootstrap creates LOG.md when absent (isolated)" {
  rm -f "$LOG_FILE_OVERRIDE"
  run bash "$SCRIPT" --bootstrap
  [ "$status" -eq 0 ]
  [ -f "$LOG_FILE_OVERRIDE" ]
  run grep -E '# Specs Lifecycle Log' "$LOG_FILE_OVERRIDE"
  [ "$status" -eq 0 ]
}

# ── SE-500 S1: specs heredadas fuera del espacio SE- ───────────────────────

@test "SE-500: legacy SPEC-NNN id changes status without any LOG entry" {
  printf -- '---\nspec_id: SPEC-9100\nstatus: PROPOSED\n---\n' > "$TMPDIR_SL/SPEC-9100.md"
  printf '# Specs Lifecycle Log\n\n## 2026-01-01 SE-1 PROPOSED\n' > "$LOG_FILE_OVERRIDE"
  before=$(sha256sum "$LOG_FILE_OVERRIDE")
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SPEC-9100.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SPEC-9100.md")" --no-timeline
  [ "$status" -eq 0 ]
  [[ "$output" == *"SPEC-9100"*"SE-500"* ]]
  grep -q '^status: APPROVED' "$TMPDIR_SL/SPEC-9100.md"
  [ ! -d "$TMPDIR_SL/LOG.d" ]
  [ "$(sha256sum "$LOG_FILE_OVERRIDE")" = "$before" ]
}

@test "SE-500: malformed SE- id with lowercase suffix is still rejected" {
  printf -- '---\nspec_id: SE-12a\nstatus: PROPOSED\n---\n' > "$TMPDIR_SL/SE-12a.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-12a.md" --status APPROVED --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-12a.md"
}

@test "SE-500: LOG_FILE_OVERRIDE alone also isolates LOG.d fragments" {
  unset PROPUESTAS_DIR_OVERRIDE
  iso="$TMPDIR_SL/iso"; mkdir -p "$iso" "$FAKE/docs/propuestas"
  printf -- '---\nspec_id: SE-9101\nstatus: PROPOSED\n---\n' > "$FAKE/docs/propuestas/SE-9101.md"
  real_before=$(ls -A "$REPO_ROOT/docs/propuestas/LOG.d" | sha256sum)
  LOG_FILE_OVERRIDE="$iso/LOG.md" run bash "$SCRIPT" --spec "$FAKE/docs/propuestas/SE-9101.md" --status APPROVED --approval-signature "$(sign_approval "$FAKE/docs/propuestas/SE-9101.md")" --no-timeline
  [ "$status" -eq 0 ]
  [ -f "$iso/LOG.d/SE-9101-APPROVED.md" ]
  [ "$(ls -A "$REPO_ROOT/docs/propuestas/LOG.d" | sha256sum)" = "$real_before" ]
}

# ── Auditoría 6 (spec-ciclo-vida): transiciones, frontmatter y status ──────

@test "AUD6 P1: PROPOSED -> IMPLEMENTED is rejected and leaves spec and log untouched" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status IMPLEMENTED --no-timeline
  [ "$status" -eq 1 ]
  [[ "$output" == *"no permitida"* ]]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
  [ ! -e "$TMPDIR_SL/LOG.d/SE-9001-IMPLEMENTED.md" ]
}

@test "AUD6 P1: PROPOSED -> APPROVED without --approval-signature is rejected" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --no-timeline
  [ "$status" -eq 1 ]
  [[ "$output" == *"--approval-signature"* ]]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
  [ ! -e "$TMPDIR_SL/LOG.d/SE-9001-APPROVED.md" ]
}

@test "AUD6 P1: --approved-by free text without a signature is rejected (invented identity)" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approved-by "Persona Revisora" --no-timeline
  [ "$status" -eq 1 ]
  [[ "$output" == *"--approval-signature"* ]]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

@test "AUD6 P1: signature by a key not in the signers file is rejected" {
  local sig; sig="$(sign_approval "$TMPDIR_SL/SE-TEST.md")"
  ssh-keygen -q -t ed25519 -N "" -f "$KEYDIR/other" >/dev/null
  printf 'operadora namespaces="savia-spec-approval" %s\n' "$(cut -d' ' -f1,2 "$KEYDIR/other.pub")" > "$FAKE/config/spec-approval-signers"
  publish_fake_main other
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$sig" --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

@test "AUD6 P1: signature with another namespace is rejected" {
  local sig; sig="$(SIGN_NS=savia-operator-grant sign_approval "$TMPDIR_SL/SE-TEST.md")"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$sig" --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

@test "AUD6 P1: signature over different spec content is rejected" {
  local sig; sig="$(sign_approval "$TMPDIR_SL/SE-TEST.md")"
  echo "cambio posterior a la firma" >> "$TMPDIR_SL/SE-TEST.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$sig" --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

@test "AUD6 P1: env override of signers is not honoured; no origin/main signers -> fail-closed" {
  local sig; sig="$(sign_approval "$TMPDIR_SL/SE-TEST.md")"
  git -C "$FAKE" update-ref -d refs/remotes/origin/main
  SAVIA_SPEC_APPROVAL_TEST_MODE=1 SAVIA_SPEC_APPROVAL_SIGNERS="$KEYDIR/signers" run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$sig" --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
}

# El bypass medido es GIT_DIR. GIT_COMMON_DIR sola ya fallaba cerrado: queda como caso negativo.
@test "r1 P1-2: GIT_DIR o GIT_COMMON_DIR de otro repo no cambian la lista de firmantes" {
  local otro="$KEYDIR/otro" var sig
  ssh-keygen -q -t ed25519 -N "" -f "$KEYDIR/intruso" >/dev/null
  mkdir -p "$otro/config"
  printf 'intruso namespaces="savia-spec-approval" %s\n' "$(cut -d' ' -f1,2 "$KEYDIR/intruso.pub")" > "$otro/config/spec-approval-signers"
  git -C "$otro" init -q . && git -C "$otro" add -A
  git -C "$otro" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m intruso
  git -C "$otro" update-ref refs/remotes/origin/main HEAD
  cp "$KEYDIR/intruso" "$KEYDIR/k"; cp "$KEYDIR/intruso.pub" "$KEYDIR/k.pub"
  sig="$(sign_approval "$TMPDIR_SL/SE-TEST.md")"
  [ -s "$sig" ]
  for var in GIT_DIR GIT_COMMON_DIR; do
    run env "$var=$otro/.git" bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$sig" --no-timeline
    [ "$status" -eq 1 ] || { echo "$var aceptó la firma ajena: $output"; return 1; }
    [[ "$output" == *"firma de aprobación no válida"* ]]
    grep -q '^status: PROPOSED' "$TMPDIR_SL/SE-TEST.md"
  done
}

@test "AUD6 P1: PROPOSED -> APPROVED -> IMPLEMENTED works and records the verified approver" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-TEST.md")" --no-timeline
  [ "$status" -eq 0 ]
  grep -q '^status: APPROVED' "$TMPDIR_SL/SE-TEST.md"
  grep -q 'operadora' "$TMPDIR_SL/LOG.d/SE-9001-APPROVED.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status IMPLEMENTED --no-timeline
  [ "$status" -eq 0 ]
  grep -q '^status: IMPLEMENTED' "$TMPDIR_SL/SE-TEST.md"
}

@test "AUD6 P1: terminal state RETIRED accepts no transition" {
  printf -- '---\nspec_id: SE-9010\nstatus: RETIRED\n---\n' > "$TMPDIR_SL/SE-RET.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-RET.md" --status PROPOSED --no-timeline
  [ "$status" -eq 1 ]
  grep -q '^status: RETIRED' "$TMPDIR_SL/SE-RET.md"
}

@test "AUD6 P1: same-state transition is rejected" {
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status PROPOSED --no-timeline
  [ "$status" -eq 1 ]
}

@test "AUD6 P2: unclosed frontmatter is rejected, spec and log untouched" {
  printf -- '---\nspec_id: SE-9011\nstatus: PROPOSED\n# sin cierre\n' > "$TMPDIR_SL/SE-OPEN.md"
  cp "$TMPDIR_SL/SE-OPEN.md" "$TMPDIR_SL/SE-OPEN.orig"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-OPEN.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-OPEN.md")" --no-timeline
  [ "$status" -eq 1 ]
  cmp "$TMPDIR_SL/SE-OPEN.md" "$TMPDIR_SL/SE-OPEN.orig"
  [ ! -e "$TMPDIR_SL/LOG.d/SE-9011-APPROVED.md" ]
}

@test "AUD6 P2: missing status: fails without writing a LOG.d fragment" {
  printf -- '---\nspec_id: SE-9012\ntitle: "x"\n---\n# body\n' > "$TMPDIR_SL/SE-NOSTAT.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-NOSTAT.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-NOSTAT.md")" --no-timeline
  [ "$status" -eq 1 ]
  [[ "$output" != *"Updated"* ]]
  [ ! -e "$TMPDIR_SL/LOG.d/SE-9012-APPROVED.md" ]
  ! grep -q '^status:' "$TMPDIR_SL/SE-NOSTAT.md"
}

@test "AUD6 P2: duplicate status: lines are rejected" {
  printf -- '---\nspec_id: SE-9013\nstatus: PROPOSED\nstatus: IMPLEMENTED\n---\n' > "$TMPDIR_SL/SE-DUP.md"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-DUP.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-DUP.md")" --no-timeline
  [ "$status" -eq 1 ]
}

@test "AUD9 P2: syntactically invalid YAML frontmatter is rejected, spec and log untouched" {
  printf -- '---\nspec_id: SE-9014\nstatus: PROPOSED\ntitle: "sin cerrar\nlist: [a, b\n---\n# body\n' > "$TMPDIR_SL/SE-BADYAML.md"
  cp "$TMPDIR_SL/SE-BADYAML.md" "$TMPDIR_SL/SE-BADYAML.orig"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/SE-BADYAML.md" --status APPROVED --approval-signature "$(sign_approval "$TMPDIR_SL/SE-BADYAML.md")" --no-timeline
  [ "$status" -eq 1 ]
  [[ "$output" == *"YAML"* ]]
  cmp "$TMPDIR_SL/SE-BADYAML.md" "$TMPDIR_SL/SE-BADYAML.orig"
  [ ! -e "$TMPDIR_SL/LOG.d/SE-9014-APPROVED.md" ]
}

# ── Confinamiento: symlink en directorio intermedio (Codex P1) ─────────────
@test "rechaza spec cuyo directorio intermedio es symlink hacia fuera de propuestas" {
  ext="$KEYDIR/ext"; mkdir -p "$ext"
  cp "$TMPDIR_SL/SE-TEST.md" "$ext/SE-TEST.md"
  ln -s "$ext" "$TMPDIR_SL/linkdir"
  before="$(sha256sum "$ext/SE-TEST.md")"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/linkdir/SE-TEST.md" --status REJECTED
  after="$(sha256sum "$ext/SE-TEST.md")"
  [ "$status" -ne 0 ]
  [ "$before" = "$after" ]
}

@test "acepta symlink de directorio que resuelve dentro de propuestas" {
  mkdir "$TMPDIR_SL/real"
  cp "$TMPDIR_SL/SE-TEST.md" "$TMPDIR_SL/real/SE-TEST.md"
  ln -s "$TMPDIR_SL/real" "$TMPDIR_SL/inlink"
  run bash "$SCRIPT" --spec "$TMPDIR_SL/inlink/SE-TEST.md" --status REJECTED
  [ "$status" -eq 0 ]
}

# ── Revisión r1: P1 specs de docs/specs/ (carpeta hermana de propuestas) ─────
@test "r1 P1: acepta spec en la carpeta hermana specs/ de propuestas" {
  PROOT="$KEYDIR/fx/docs"; mkdir -p "$PROOT/propuestas" "$PROOT/specs"
  printf -- '---\nspec_id: SE-9020\ntitle: "hermana"\nstatus: PROPOSED\n---\n' > "$PROOT/specs/SE-9020-x.spec.md"
  run env PROPUESTAS_DIR_OVERRIDE="$PROOT/propuestas" bash "$SCRIPT" --spec "$PROOT/specs/SE-9020-x.spec.md" --status DEFERRED --no-timeline
  [ "$status" -eq 0 ]
  grep -q '^status: DEFERRED' "$PROOT/specs/SE-9020-x.spec.md"
}

@test "r1 P1: sigue rechazando una spec fuera de propuestas y de specs/" {
  PROOT="$KEYDIR/fx/docs"; mkdir -p "$PROOT/propuestas" "$PROOT/otra"
  printf -- '---\nspec_id: SE-9021\ntitle: "fuera"\nstatus: PROPOSED\n---\n' > "$PROOT/otra/SE-9021.md"
  run env PROPUESTAS_DIR_OVERRIDE="$PROOT/propuestas" bash "$SCRIPT" --spec "$PROOT/otra/SE-9021.md" --status DEFERRED --no-timeline
  [ "$status" -ne 0 ]
  grep -q '^status: PROPOSED' "$PROOT/otra/SE-9021.md"
}

# ── Revisión r1: P2 el directorio temporal de verify_approval no se filtra ──
@test "r1 P2: un APPROVED con firma falsa no deja directorios temporales" {
  mkdir -p "$KEYDIR/tmpiso"
  echo basura > "$KEYDIR/falsa.sig"
  run env TMPDIR="$KEYDIR/tmpiso" bash "$SCRIPT" --spec "$TMPDIR_SL/SE-TEST.md" --status APPROVED --approval-signature "$KEYDIR/falsa.sig" --no-timeline
  [ "$status" -eq 1 ]
  [ -z "$(ls -A "$KEYDIR/tmpiso")" ]
}
