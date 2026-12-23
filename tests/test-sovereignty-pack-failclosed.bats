#!/usr/bin/env bats
# BATS tests for scripts/sovereignty-pack.sh + sovereignty-ops.sh (fail-closed)
# SPEC: SPEC-017 sovereignty pack. Audit: codex-audit sovereignty-pack (aud14).
# SCRIPT: scripts/sovereignty-ops.sh, scripts/sovereignty-pack.sh
# Safety: every test runs in a mktemp sandbox; curl/huggingface-cli are stubs.
# Problem: the pack copied ignored files, declared success after failed
#   downloads and wrote through symlinks in the destination.
# Acceptance: failed download => non-zero + no "complete"; workspace holds only
#   committed files; destination symlinks are refused.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  OPS="$REPO_ROOT/scripts/sovereignty-ops.sh"
  PACK="$REPO_ROOT/scripts/sovereignty-pack.sh"
  T="$(mktemp -d)"
  STUB="$T/stub"; mkdir -p "$STUB"
  # curl stub that always fails
  printf '#!/usr/bin/env bash\nexit 22\n' > "$STUB/curl"; chmod +x "$STUB/curl"
  export CACHE_DIR="$T/cache"; mkdir -p "$CACHE_DIR"/{python,wheels,models,ollama,bin,node,workspace}
}
teardown() { rm -rf "$T"; }

# run a snippet with ops sourced under the same strict mode as the pack
ops() {
  PATH="$STUB:$PATH" bash -c 'set -euo pipefail; DRY_RUN=false; TIER=1; ARCH=amd64
    ROOT_DIR="${ROOT_DIR_T:-/nonexistent}"; DEST="${DEST_T:-}"; source "$1"; shift; eval "$@"' _ "$OPS" "$@"
}

@test "cached_download: failed curl returns non-zero and leaves no file" {
  run ops 'cached_download http://x "$CACHE_DIR/bin/f" f'
  [ "$status" -ne 0 ]
  [ ! -e "$CACHE_DIR/bin/f" ]
  [ ! -e "$CACHE_DIR/bin/f.tmp" ]
}

@test "download_hf_model: failing huggingface-cli is not reported as success" {
  printf '#!/usr/bin/env bash\necho boom; exit 1\n' > "$STUB/huggingface-cli"; chmod +x "$STUB/huggingface-cli"
  run ops 'download_hf_model r/m "$CACHE_DIR/models/m" m'
  [ "$status" -ne 0 ]
  [ ! -d "$CACHE_DIR/models/m" ]
}

@test "download_hf_model: failed curl fallback is not reported as success" {
  # PATH without huggingface-cli
  D="$T/bin"; mkdir -p "$D"
  for b in find wc mkdir rm mv tail dirname cat python3; do ln -s "$(command -v $b)" "$D/$b"; done
  cp "$STUB/curl" "$D/curl"
  run env PATH="$D" "$BASH" -c 'set -euo pipefail; DRY_RUN=false; source "$1"; download_hf_model r/m "$CACHE_DIR/models/m" m' _ "$OPS"
  [ "$status" -ne 0 ]
  [[ "$output" != *"✓"*"m"* || "$output" == *"failed"* ]]
  [ ! -d "$CACHE_DIR/models/m" ]
}

@test "pack: failing download aborts without 'Sovereignty pack complete'" {
  run env PATH="$STUB:$PATH" SAVIA_SOVEREIGNTY_CACHE="$T/c2" bash "$PACK" --tier 1
  [ "$status" -ne 0 ]
  [[ "$output" != *"Sovereignty pack complete"* ]]
}

@test "pack: hostile --tier is rejected and never executed" {
  run env HOME="$T" PATH="$STUB:$PATH" SAVIA_SOVEREIGNTY_CACHE="$T/c3" \
    bash "$PACK" --tier "HOME[\$(touch $T/pwned)]" --dry-run
  [ "$status" -ne 0 ]
  [ ! -e "$T/pwned" ]
  [[ "$output" == *"--tier must be 1, 2 or 3"* ]]
  [[ "$output" != *"Sovereignty pack complete"* ]]
}

@test "pack: --tier 2 dry-run is still accepted" {
  run env HOME="$T" PATH="$STUB:$PATH" SAVIA_SOVEREIGNTY_CACHE="$T/c4" bash "$PACK" --tier 2 --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Node.js"* ]]
}

@test "verify_pack: empty cache is rejected" {
  run ops 'verify_pack'
  [ "$status" -ne 0 ]
  [[ "$output" == *"incomplete"* ]]
}

@test "download_workspace: no cp fallback when clone fails (ignored files stay out)" {
  SRC="$T/src"; mkdir -p "$SRC"; echo secret > "$SRC/.env"   # not a git repo
  rm -rf "$CACHE_DIR/workspace"
  ROOT_DIR_T="$SRC" run ops 'download_workspace'
  [ "$status" -ne 0 ]
  [ ! -e "$CACHE_DIR/workspace/.env" ]
}

@test "download_workspace: ignored files of the checkout are not packaged" {
  SRC="$T/src"; mkdir -p "$SRC"
  git -C "$SRC" init -q; git -C "$SRC" config user.email t@t; git -C "$SRC" config user.name t
  echo '.env' > "$SRC/.gitignore"; echo ok > "$SRC/README.md"
  git -C "$SRC" add -A; git -C "$SRC" commit -qm init
  echo secret > "$SRC/.env"
  rm -rf "$CACHE_DIR/workspace"
  ROOT_DIR_T="$SRC" run ops 'download_workspace'
  [ "$status" -eq 0 ]
  [ -f "$CACHE_DIR/workspace/README.md" ]
  [ ! -e "$CACHE_DIR/workspace/.env" ]
}

@test "download_workspace: cache holding ignored files is rejected" {
  W="$CACHE_DIR/workspace"; rm -rf "$W"; mkdir -p "$W"
  git -C "$W" init -q; git -C "$W" config user.email t@t; git -C "$W" config user.name t
  echo '.env' > "$W/.gitignore"; git -C "$W" add -A; git -C "$W" commit -qm i
  echo secret > "$W/.env"
  run ops 'download_workspace'
  [ "$status" -ne 0 ]
}

@test "copy_to_usb: SAVIA-USB symlink is refused and target untouched" {
  mkdir -p "$T/dest" "$T/elsewhere"; ln -s "$T/elsewhere" "$T/dest/SAVIA-USB"
  echo x > "$CACHE_DIR/bin/a"
  DEST_T="$T/dest" run ops 'copy_to_usb'
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$T/elsewhere")" ]
}

@test "copy_to_usb: DEST symlink is refused" {
  mkdir -p "$T/real"; ln -s "$T/real" "$T/link"
  DEST_T="$T/link" run ops 'copy_to_usb'
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$T/real")" ]
}

@test "copy_to_usb: symlink inside existing SAVIA-USB is refused" {
  mkdir -p "$T/dest/SAVIA-USB" "$T/elsewhere"; ln -s "$T/elsewhere" "$T/dest/SAVIA-USB/bin"
  mkdir -p "$CACHE_DIR/bin"; echo x > "$CACHE_DIR/bin/a"
  DEST_T="$T/dest" run ops 'copy_to_usb'
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$T/elsewhere")" ]
}

@test "copy_to_usb: install.sh symlink is refused, victim untouched" {
  mkdir -p "$T/dest/SAVIA-USB"; echo keep > "$T/victim"
  ln -s "$T/victim" "$T/dest/SAVIA-USB/install.sh"
  DEST_T="$T/dest" run ops 'copy_to_usb'
  [ "$status" -ne 0 ]
  [ "$(cat "$T/victim")" = "keep" ]
}

@test "copy_to_usb: clean destination works" {
  mkdir -p "$T/dest"; echo x > "$CACHE_DIR/bin/a"
  DEST_T="$T/dest" run ops 'copy_to_usb'
  [ "$status" -eq 0 ]
  [ -x "$T/dest/SAVIA-USB/install.sh" ]
  [ -f "$T/dest/SAVIA-USB/bin/a" ]
}

@test "copy_to_usb: second run over the same USB with a versioned internal symlink works" {
  mkdir -p "$T/dest" "$CACHE_DIR/workspace/real"; echo x > "$CACHE_DIR/workspace/real/f"
  ln -s real "$CACHE_DIR/workspace/skills"
  DEST_T="$T/dest" run ops "copy_to_usb"
  [ "$status" -eq 0 ]
  DEST_T="$T/dest" run ops "copy_to_usb"
  [ "$status" -eq 0 ]
  [ -L "$T/dest/SAVIA-USB/workspace/skills" ]
  [ -f "$T/dest/SAVIA-USB/workspace/real/f" ]
}

@test "download_hf_model: cli-only repo without huggingface-cli fails explaining it, no curl" {
  D="$T/bin"; mkdir -p "$D"
  for b in find wc mkdir rm mv tail dirname cat python3; do ln -s "$(command -v $b)" "$D/$b"; done
  printf '#!/usr/bin/env bash\ntouch "%s/curl-called"\nexit 22\n' "$T" > "$D/curl"; chmod +x "$D/curl"
  run env PATH="$D" "$BASH" -c 'set -euo pipefail; DRY_RUN=false; source "$1"; download_hf_model r/m "$CACHE_DIR/models/m" m cli-only' _ "$OPS"
  [ "$status" -ne 0 ]
  [[ "$output" == *"huggingface-cli"* ]]
  [ ! -e "$T/curl-called" ]
  [ ! -d "$CACHE_DIR/models/m" ]
}

@test "copy_to_usb: internal symlink pointing outside the USB is still refused" {
  mkdir -p "$T/dest/SAVIA-USB/workspace" "$T/elsewhere"
  ln -s "$T/elsewhere" "$T/dest/SAVIA-USB/workspace/out"
  DEST_T="$T/dest" run ops "copy_to_usb"
  [ "$status" -ne 0 ]
  [ -z "$(ls -A "$T/elsewhere")" ]
}
