#!/usr/bin/env bash
set -uo pipefail
# credential-proxy.sh — Managed Agents pattern: credential isolation
#
# Inspired by Anthropic's Managed Agents "Vault + Proxy" pattern.
# Agents call this proxy instead of reading credential files directly.
# The proxy reads the credential, executes the operation, and returns
# only the result — the credential never enters the agent's context.
#
# Usage:
#   bash scripts/credential-proxy.sh git-push [remote] [branch]
#   bash scripts/credential-proxy.sh git-clone [url] [dest]
#   bash scripts/credential-proxy.sh api-call [service] [endpoint] [method]
#   bash scripts/credential-proxy.sh status
#
# Security: credentials are read from files, used in subshell, never echoed.
# The agent sees only exit codes and sanitized output.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Credential file locations (never hardcoded values)
GITHUB_PAT_FILE="${GITHUB_PAT_FILE:-$HOME/.azure/devops-pat}"
AZDO_PAT_FILE="${AZDO_PAT_FILE:-$HOME/.azure/devops-pat}"
GRAPH_SECRET_FILE="${GRAPH_SECRET_FILE:-$HOME/.azure/graph-secret}"
MIRO_TOKEN_FILE="${MIRO_TOKEN_FILE:-$HOME/.azure/miro-token}"

# Audit log (append-only, gitignored)
AUDIT_LOG="${CREDENTIAL_PROXY_LOG:-$HOME/.savia/credential-proxy-audit.jsonl}"

log_audit() {
  local operation="$1" service="$2" result="$3"
  mkdir -p "$(dirname "$AUDIT_LOG")"
  printf '{"ts":"%s","op":"%s","service":"%s","result":"%s","pid":%d}\n' \
    "$(date -Iseconds)" "$operation" "$service" "$result" $$ >> "$AUDIT_LOG"
}

sanitize_output() {
  # Strip any credential-like patterns from command output
  sed -E \
    -e 's/(https?:\/\/)[^@]*@/\1***@/g' \
    -e 's/(Authorization: )(Bearer |Basic )[^ ]*/\1\2***/g' \
    -e 's/(password|token|secret|pat)[=: ]+[^ "'\'']+/\1=***/gi'
}

# ── Operations ─────────────────────────────────────────────────────────────

# Hosts autorizados a recibir la credencial (lista separada por espacios).
# Auditoría 2026-12-11: sin esta lista el proxy entregaba el PAT a cualquier host.
CP_GIT_HOSTS="${CP_GIT_HOSTS:-github.com}"
CP_API_HOSTS="${CP_API_HOSTS:-dev.azure.com}"
export CP_GIT_HOSTS

# host_of URL → imprime el host si es https sin userinfo; si no, falla.
host_of() {
  local url="$1" rest host
  [[ "$url" == https://* ]] || return 1
  rest="${url#https://}"
  rest="${rest%%[/?#]*}"
  [[ "$rest" == *@* ]] && return 1
  # Sin cortar el puerto: con puerto explícito git envía host=host:puerto, que
  # no está en la lista, y la URL se rechaza de entrada.
  host="$rest"
  [[ -n "$host" ]] || return 1
  printf '%s' "$host" | tr '[:upper:]' '[:lower:]'
}

# host_allowed URL "lista" → 0 si el host de la URL está en la lista.
host_allowed() {
  local host
  host=$(host_of "$1") || return 1
  [[ " $2 " == *" $host "* ]]
}

# Git credential helper: literal text, the PAT comes from CP_GIT_PAT in the
# environment of the git process (not visible in ps like argv is).
# Solo responde a protocol=https con host en CP_GIT_HOSTS: cubre el envío,
# la clonación, las redirecciones y insteadOf.
# shellcheck disable=SC2016
CP_GIT_HELPER='!f() { test "$1" = get || return 0; h=; p=; while IFS== read -r k v; do case "$k" in host) h=$(printf %s "$v" | tr "[:upper:]" "[:lower:]");; protocol) p=$v;; esac; done; test "$p" = https || return 0; case " $CP_GIT_HOSTS " in *" $h "*) ;; *) return 0;; esac; echo username=x-access-token; printf "password=%s\n" "$CP_GIT_PAT"; }; f'

cmd_git_push() {
  local remote="${1:-origin}" branch="${2:-}"
  [[ -z "$branch" ]] && branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "main")

  if [[ ! -f "$GITHUB_PAT_FILE" ]]; then
    echo "ERROR: PAT file not found at $GITHUB_PAT_FILE" >&2
    log_audit "git-push" "github" "error:no-pat-file"
    return 1
  fi

  # Read PAT in subshell — never exported to caller environment
  local result
  result=$(
    CP_GIT_PAT=$(cat "$GITHUB_PAT_FILE" 2>/dev/null | tr -d '[:space:]')
    export CP_GIT_PAT
    # The helper reads the PAT from the environment of git only: the
    # secret never appears in argv (ps, /proc/*/cmdline).
    git -c credential.helper= -c credential.helper="$CP_GIT_HELPER" \
      push "$remote" "$branch" 2>&1
  ) || {
    echo "$result" | sanitize_output >&2
    log_audit "git-push" "github" "error:push-failed"
    return 1
  }

  echo "$result" | sanitize_output
  log_audit "git-push" "github" "ok"
}

cmd_git_clone() {
  local url="${1:-}" dest="${2:-.}"

  if [[ -z "$url" ]]; then
    echo "ERROR: URL required" >&2
    return 1
  fi

  if ! host_allowed "$url" "$CP_GIT_HOSTS"; then
    echo "ERROR: URL rechazada: solo https sin credenciales en hosts autorizados ($CP_GIT_HOSTS)" >&2
    log_audit "git-clone" "github" "error:host-not-allowed"
    return 1
  fi

  if [[ ! -f "$GITHUB_PAT_FILE" ]]; then
    echo "ERROR: PAT file not found" >&2
    log_audit "git-clone" "github" "error:no-pat-file"
    return 1
  fi

  local result
  result=$(
    CP_GIT_PAT=$(cat "$GITHUB_PAT_FILE" 2>/dev/null | tr -d '[:space:]')
    export CP_GIT_PAT
    # Same helper as git-push: no PAT in the URL, in argv or in .git/config.
    git -c credential.helper= -c credential.helper="$CP_GIT_HELPER" \
      clone -- "$url" "$dest" 2>&1
  ) || {
    echo "$result" | sanitize_output >&2
    log_audit "git-clone" "github" "error:clone-failed"
    return 1
  }

  echo "$result" | sanitize_output
  log_audit "git-clone" "github" "ok"
}

cmd_api_call() {
  local service="${1:-}" endpoint="${2:-}" method="${3:-GET}"

  case "$service" in
    azdo|azure-devops)
      if ! host_allowed "$endpoint" "$CP_API_HOSTS"; then
        echo "ERROR: endpoint rechazado: solo https sin credenciales en hosts autorizados ($CP_API_HOSTS)" >&2
        log_audit "api-call" "azdo" "error:host-not-allowed"
        return 1
      fi
      if [[ ! -f "$AZDO_PAT_FILE" ]]; then
        echo "ERROR: Azure DevOps PAT not found" >&2
        log_audit "api-call" "azdo" "error:no-pat"
        return 1
      fi
      local result
      result=$(
        _PAT=$(cat "$AZDO_PAT_FILE" 2>/dev/null | tr -d '[:space:]')
        _AUTH=$(printf ':%s' "$_PAT" | base64 | tr -d '\n')
        # Header via curl config on stdin: the PAT never reaches argv.
        printf 'header = "Authorization: Basic %s"\n' "$_AUTH" |
          curl -s --config - -X "$method" \
            -H "Content-Type: application/json" -- "$endpoint" 2>&1
      )
      echo "$result" | sanitize_output
      log_audit "api-call" "azdo" "ok"
      ;;
    graph|microsoft-graph)
      if [[ ! -f "$GRAPH_SECRET_FILE" ]]; then
        echo "ERROR: Graph secret not found" >&2
        log_audit "api-call" "graph" "error:no-secret"
        return 1
      fi
      echo "ERROR: Graph API calls require OAuth flow — use MCP connector" >&2
      log_audit "api-call" "graph" "error:not-implemented"
      return 1
      ;;
    *)
      echo "ERROR: Unknown service '$service'. Supported: azdo, graph" >&2
      return 1
      ;;
  esac
}

cmd_status() {
  echo "Credential Proxy Status (Managed Agents pattern)"
  echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

  _check_cred() {
    local name="$1" path="$2"
    if [[ -f "$path" ]]; then
      local age_h
      age_h=$(( ($(date +%s) - $(stat -c %Y "$path" 2>/dev/null || stat -f %m "$path" 2>/dev/null || echo 0)) / 3600 ))
      printf "  %-20s %-8s %s (age: %dh)\n" "$name" "OK" "$path" "$age_h"
    else
      printf "  %-20s %-8s %s\n" "$name" "MISSING" "$path"
    fi
  }

  _check_cred "GitHub/AzDO PAT" "$GITHUB_PAT_FILE"
  _check_cred "Graph Secret" "$GRAPH_SECRET_FILE"
  _check_cred "Miro Token" "$MIRO_TOKEN_FILE"

  echo ""
  if [[ -f "$AUDIT_LOG" ]]; then
    local count
    count=$(wc -l < "$AUDIT_LOG")
    echo "  Audit log: $AUDIT_LOG ($count entries)"
    echo "  Last 3 operations:"
    tail -3 "$AUDIT_LOG" | while IFS= read -r line; do
      echo "    $line"
    done
  else
    echo "  Audit log: not yet created"
  fi
}

# ── Main ───────────────────────────────────────────────────────────────────

case "${1:-status}" in
  git-push)   shift; cmd_git_push "$@" ;;
  git-clone)  shift; cmd_git_clone "$@" ;;
  api-call)   shift; cmd_api_call "$@" ;;
  status)     cmd_status ;;
  *)          echo "Usage: credential-proxy.sh {git-push|git-clone|api-call|status}" >&2; exit 1 ;;
esac
