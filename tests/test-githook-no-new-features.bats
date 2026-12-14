#!/usr/bin/env bats
# SE-291 — recorrido completo: git commit real → .githooks/pre-commit → pre-commit-no-new-features.sh
# Auditoría gates-cierre (2026-12-14), P2-1: el hook figuraba «activo via OpenCode» pero ni el
# registro TS ni el pre-commit distribuido lo ejecutaban. La autoridad es git: el pre-commit
# versionado lo llama, igual para Claude Code, OpenCode y una terminal.

setup() {
  export GIT_AUTHOR_NAME="bats" GIT_AUTHOR_EMAIL="bats@example.invalid"
  export GIT_COMMITTER_NAME="bats" GIT_COMMITTER_EMAIL="bats@example.invalid"
  SRC="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  R="$(mktemp -d)"
  git -C "$R" init --quiet
  git -C "$R" commit --allow-empty -m initial --quiet
  git -C "$R" update-ref refs/remotes/origin/main HEAD
  git -C "$R" checkout -b agent/se291-test --quiet
  mkdir -p "$R/.githooks" "$R/.claude/hooks"
  cp "$SRC/.githooks/pre-commit" "$R/.githooks/pre-commit"
  cp "$SRC/.claude/hooks/pre-commit-no-new-features.sh" "$R/.claude/hooks/"
  chmod +x "$R/.githooks/pre-commit"
  # Los hooks se activan después de commitear el propio fixture.
  git -C "$R" add .githooks .claude
  git -C "$R" commit -m "fixture hooks" --quiet
  git -C "$R" config core.hooksPath .githooks
  mkdir -p "$R/.bin"
  printf '#!/usr/bin/env bash\necho "${STUB_PR:-}"\n' > "$R/.bin/gh"
  chmod +x "$R/.bin/gh"
  export PATH="$R/.bin:$PATH"
}

teardown() {
  cd /
  rm -rf "$R"
}

@test "git commit real: PR abierta + directorio de código nuevo → commit rechazado" {
  export STUB_PR=42
  mkdir -p "$R/src/newmod"
  echo "x" > "$R/src/newmod/a.py"
  git -C "$R" add src/newmod/a.py
  run git -C "$R" commit -m "feature nueva" --quiet
  [ "$status" -ne 0 ]
  [[ "$output" == *"New directory: src/newmod/"* ]]
  run git -C "$R" log --oneline -1
  [[ "$output" == *"fixture hooks"* ]]
}

@test "git commit real: sin PR abierta → commit permitido" {
  export STUB_PR=""
  mkdir -p "$R/src/newmod"
  echo "x" > "$R/src/newmod/a.py"
  git -C "$R" add src/newmod/a.py
  run git -C "$R" commit -m "feature nueva" --quiet
  [ "$status" -eq 0 ]
}

@test "git commit real: PR abierta + arreglo en fichero existente → commit permitido" {
  export STUB_PR=42
  echo "v2" >> "$R/.githooks/pre-commit"
  git -C "$R" add .githooks/pre-commit
  run git -C "$R" commit -m "arreglo" --quiet
  [ "$status" -eq 0 ]
}

@test "el pre-commit versionado invoca el hook" {
  grep -q 'pre-commit-no-new-features.sh' "$SRC/.githooks/pre-commit"
}

@test "el instalador clásico también lo ejecuta" {
  grep -q 'pre-commit-no-new-features.sh' "$SRC/scripts/install-git-hooks.sh"
}
