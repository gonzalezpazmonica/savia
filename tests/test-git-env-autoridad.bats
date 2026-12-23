#!/usr/bin/env bats
# Las variables GIT_* heredadas no cambian lo que un guion con autoridad lee de git.
# Cada caso: repositorio temporal propio («real») y uno ajeno («otro»).
# Ref: SE-343, SE-362, SE-501, autonomous-safety.md

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  T="$(mktemp -d)"
  REAL="$T/real"; OTHER="$T/otro"
  # El runner puede traer GIT_* propias: los repos del test no deben verlas.
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  export HOME="$T/home" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mkdir -p "$HOME"
}

teardown() { rm -rf "$T"; }

# new_repo <dir> <origen> — commitea lo que haya en <dir> y lo publica como origin/main.
new_repo() {
  git -C "$1" init -q -b main
  git -C "$1" remote add origin "$2"
  publish "$1"
}
publish() {
  git -C "$1" add -A
  git -C "$1" commit -q --allow-empty -m x
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}

# ── confidentiality-sign.sh verify-main: a qué commit se refiere el ref ──
@test "confidentiality-sign verify-main: GIT_DIR heredado no cambia el commit auditado" {
  mkdir -p "$REAL/scripts" "$OTHER"
  cp "$ROOT/scripts/confidentiality-sign.sh" "$REAL/scripts/"
  new_repo "$REAL" https://github.com/test-org/repo-a.git
  : > "$OTHER/f"; new_repo "$OTHER" https://github.com/test-org/repo-a.git
  audited="$(git -C "$OTHER" rev-parse HEAD)"
  # gh simulado: solo el commit del repo ajeno tiene ejecución de auditoría.
  printf '#!/bin/bash\ncase "$2" in *%s*) echo %q ;; *) echo %q ;; esac\n' "$audited" \
    "{\"workflow_runs\":[{\"id\":1,\"path\":\".github/workflows/confidentiality-main.yml\",\"event\":\"push\",\"head_branch\":\"main\",\"head_sha\":\"$audited\",\"conclusion\":\"success\"}]}" \
    '{"workflow_runs":[]}' > "$T/gh"
  chmod +x "$T/gh"
  cd "$REAL"
  run env SAVIA_GH="$T/gh" SAVIA_GH_REPO=test-org/repo-a GIT_DIR="$OTHER/.git" bash scripts/confidentiality-sign.sh verify-main origin/main
  [ "$status" -eq 1 ]
}
