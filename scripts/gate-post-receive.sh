#!/usr/bin/env bash
# scripts/gate-post-receive.sh — SE-255
# Installed as post-receive hook in the bare gate repo.
# Clones the pushed branch into a temp worktree, runs pr-plan,
# signs confidentiality, and forwards to upstream if green.
set -euo pipefail

WORKTREE=""
cleanup() {
  if [[ -n "$WORKTREE" && -d "$WORKTREE" ]]; then
    rm -rf "$WORKTREE"
  fi
}
trap cleanup EXIT

GATE_REMOTE="upstream"
GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'

# Cache upstream URL from bare repo
UPSTREAM_URL=$(git remote get-url upstream 2>/dev/null || echo "")
ZERO="0000000000000000000000000000000000000000"
RC=0

while read -r old_sha new_sha ref; do
  [[ "$ref" =~ ^refs/heads/ ]] || continue
  # Borrados: los rechaza pre-receive; aquí no hay nada que validar ni reenviar.
  [[ "$new_sha" == "$ZERO" ]] && continue
  branch="${ref#refs/heads/}"
  echo ""
  echo "=== Gate: $branch ==="

  # Detect bare repo path. $GIT_DIR may be '.' (relative) in hook context.
  WORKTREE=$(mktemp -d)
  GATE_REPO="$(cd "${GIT_DIR:-.}" && pwd)"
  unset GIT_DIR
  unset GIT_WORK_TREE
  git init --quiet "$WORKTREE"
  cd "$WORKTREE"

  if ! git fetch --quiet "$GATE_REPO" "$branch" 2>/dev/null; then
    echo -e "  ${RED}GATE ERROR${NC}: fetch failed (repo=$GATE_REPO branch=$branch)"
    RC=1
    continue
  fi
  git checkout -b "$branch" FETCH_HEAD --quiet 2>/dev/null || true

  [[ -n "$UPSTREAM_URL" ]] && git remote add upstream "$UPSTREAM_URL" 2>/dev/null || true

  echo "  Running pr-plan --gate-mode ..."
  echo ""

  if bash scripts/pr-plan.sh --gate-mode 2>&1; then
    echo ""
    echo -e "  pr-plan: ${GREEN}PASS${NC}"

    # SE-501: sin firma versionada; pr-plan --gate-mode ya ejecutó el escaneo (G7) y G20.

    echo "  Forwarding to $GATE_REMOTE/$branch ..."
    # Sin reenvío forzado: si upstream ya tiene la rama, se rebasa sobre ella y
    # cualquier fallo (fetch, rebase, envío) corta el reenvío y marca error.
    if git ls-remote --exit-code --heads "$GATE_REMOTE" "$branch" >/dev/null 2>&1; then
      if ! git fetch --quiet "$GATE_REMOTE" "$branch" 2>&1 || ! git rebase FETCH_HEAD 2>&1; then
        git rebase --abort 2>/dev/null || true
        echo -e "${RED}=== GATE ERROR${NC}: fetch/rebase contra upstream falló; no se reenvía $branch ==="
        RC=1
        continue
      fi
    fi
    if git push "$GATE_REMOTE" "HEAD:refs/heads/$branch" 2>&1; then
      echo -e "${GREEN}=== GATE PASSED -> $GATE_REMOTE/$branch ===${NC}"
    else
      echo -e "${RED}=== GATE ERROR${NC}: reenvío falló ==="
      RC=1
    fi
  else
    echo ""
    echo -e "${RED}=== GATE BLOCKED${NC}: pr-plan failed for $branch ==="
    RC=1
  fi
done

# Límite conocido: git ignora el código de salida de post-receive. Este RC solo
# llega a quien invoque el hook a mano; el cliente de `git push` ve éxito aunque
# el gate bloquee, y la ref bloqueada permanece en el repo bare (no llega al
# upstream). Rechazar el envío exigiría ejecutar pr-plan en pre-receive.
exit "$RC"
