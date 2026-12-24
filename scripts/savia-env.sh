#!/usr/bin/env bash
# savia-env.sh — Provider-agnostic environment layer (SPEC-127 Slice 1)
#
# Single source of truth for workspace path and provider detection.
# Hooks, scripts and skills MUST source this instead of hard-coding
# CLAUDE_PROJECT_DIR or assuming a specific provider.
#
# Usage:
#   source scripts/savia-env.sh          # export SAVIA_WORKSPACE_DIR + SAVIA_PROVIDER
#   bash scripts/savia-env.sh workspace  # one-shot: print SAVIA_WORKSPACE_DIR
#   bash scripts/savia-env.sh provider   # one-shot: print SAVIA_PROVIDER
set -uo pipefail

# ── Capability probes ────────────────────────────────────────────────────────
savia_has_hooks() {
  case "${SAVIA_PROVIDER:-}" in
    copilot)  return 1 ;;  # OpenCode-Copilot Enterprise: zero hook surface
    localai)  return 0 ;;  # LocalAI runs under Claude Code / OpenCode shell
    claude)   return 0 ;;  # Full PreToolUse/PostToolUse/Stop surface
    unknown)  return 0 ;;  # Permissive: let downstream gates catch gaps
    *)        return 0 ;;  # OpenCode-Claude: ~25 events via plugin TS
  esac
}

savia_has_slash_commands() {
  case "${SAVIA_PROVIDER:-}" in
    copilot)  return 1 ;;  # Zero slash mechanism
    claude)   return 0 ;;  # Native slash commands
    localai)  return 0 ;;  # AI coding assistant shell
    unknown)  return 0 ;;  # Permissive
    *)        return 0 ;;  # OpenCode-Claude: .opencode/commands/
  esac
}

# ── Resolve workspace dir (fallback chain) ───────────────────────────────────
_resolve_workspace() {
  # 1. Explicit override (any provider)
  if [[ -n "${SAVIA_WORKSPACE_DIR:-}" ]]; then
    echo "$SAVIA_WORKSPACE_DIR"
    return
  fi

  # 2. Claude Code native
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    echo "$CLAUDE_PROJECT_DIR"
    return
  fi

  # 3. OpenCode v1.14+
  if [[ -n "${OPENCODE_PROJECT_DIR:-}" ]]; then
    echo "$OPENCODE_PROJECT_DIR"
    return
  fi

  # 4. git root
  local git_root
  git_root=$(git rev-parse --show-toplevel 2>/dev/null) || true
  if [[ -n "${git_root:-}" ]]; then
    echo "$git_root"
    return
  fi

  # 5. Last resort
  pwd
}

# ── Resolve project slug ─────────────────────────────────────────────────────
# Fallback chain:
#   1) $SAVIA_PROJECT_SLUG (explicit operator override)
#   2) git branch matches projects/<slug> or project/<slug>
#   3) $SAVIA_WORKSPACE_DIR/projects/ contains exactly one subdir
#   4) Empty string (workspace without active project is valid)
_resolve_project_slug() {
  # 1. Explicit override
  if [[ -n "${SAVIA_PROJECT_SLUG:-}" ]]; then
    echo "$SAVIA_PROJECT_SLUG"
    return
  fi

  # 2. Branch prefix
  local branch
  branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) || true
  if [[ -n "${branch:-}" ]]; then
    case "$branch" in
      projects/*) echo "${branch#projects/}"; return ;;
      project/*)  echo "${branch#project/}";  return ;;
    esac
  fi

  # 3. Single subdir in projects/
  local ws
  ws=$(_resolve_workspace)
  if [[ -d "$ws/projects" ]]; then
    local subdirs=()
    local entry
    for entry in "$ws/projects"/*/; do
      [[ -d "$entry" ]] || continue
      # Sin `basename`: decenas de hooks cargan este fichero y sería un proceso por proyecto y llamada.
      entry="${entry%/}"
      subdirs+=("${entry##*/}")
    done
    if [[ ${#subdirs[@]} -eq 1 ]]; then
      echo "${subdirs[0]}"
      return
    fi
  fi

  # 4. Empty (not an error)
  echo ""
}

# ── Detect provider (precedence chain) ───────────────────────────────────────
_resolve_provider() {
  # 1. Operator override
  if [[ -n "${SAVIA_PROVIDER:-}" ]]; then
    echo "$SAVIA_PROVIDER"
    return
  fi

  # 2. ANTHROPIC_BASE_URL points to localhost/localai
  local base_url="${ANTHROPIC_BASE_URL:-}"
  if [[ -n "$base_url" ]] && [[ "$base_url" == *"localhost"* || "$base_url" == *"127.0.0.1"* || "$base_url" == *"localai"* ]]; then
    echo "localai"
    return
  fi

  # 3. Copilot tokens present
  if [[ -n "${COPILOT_TOKEN:-}" || -n "${GITHUB_COPILOT_TOKEN:-}" ]]; then
    echo "copilot"
    return
  fi

  # 4. OpenCode provider env
  if [[ -n "${OPENCODE_PROVIDER:-}" ]]; then
    echo "$OPENCODE_PROVIDER"
    return
  fi

  # 5. Claude Code native
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    echo "claude"
    return
  fi

  # 6. Unknown
  echo "unknown"
}

# ── Tier-based model resolution (SPEC-127 Slice 1) ────────────────────────────
# Resolves a capability tier (heavy/mid/fast) or legacy short name
# (opus/sonnet/haiku) to the user's provider-specific model ID
# declared in ~/.savia/preferences.yaml.
#
# Falls through to preferences.yaml on first call; caches result in
# SAVIA_MODEL_{HEAVY,MID,FAST} env vars for subsequent calls (no
# repeated YAML parsing).
savia_resolve_model() {
  local tier="$1"
  local prefs_file="${HOME}/.savia/preferences.yaml"

  _read_pref() {
    local key="$1"
    awk -v k="^${key}:" '
      $0 ~ k { sub(k, ""); sub(/^[[:space:]]+/, ""); gsub(/^"|"$/, ""); gsub(/^\047|\047$/, ""); print; exit }
    ' "$prefs_file" 2>/dev/null
  }

  # SE-313: provider prefix is mandatory (see section 0 of SE-313 spec).
  # Defensa ante IDs sin prefijo en preferences: si el ID no lleva provider/,
  # se prefija solo cuando el ID corto pertenece al provider configurado
  # (ej. `deepseek-v4-pro` → `deepseek/deepseek-v4-pro`). IDs canónicos de
  # otros vendors (claude-*, gpt-*, ...) se preservan intactos.
  _prefixed() {
    local id="$1"
    [[ -z "$id" ]] && { echo ""; return; }
    if [[ "$id" == */* ]]; then
      echo "$id"
    else
      local provider
      provider="$(_read_pref "provider")"
      [[ -z "$provider" ]] && provider="deepseek"
      if [[ "$id" == "$provider-"* ]]; then
        echo "${provider}/${id}"
      else
        echo "$id"
      fi
    fi
  }

  # Per-frontend local tier definition wins over legacy model_<tier>:
  #   tiers:
  #     <frontend>:        # claude-code | opencode | codex
  #       heavy: <model>
  # Precedence: explicit SAVIA_MODEL_<TIER> env > tiers.<frontend> > default/legacy.
  local _explicit_var="SAVIA_MODEL_${tier^^}"
  case "$tier" in heavy|mid|fast)
    local _fe_skip=0; [[ -n "${!_explicit_var:-}" ]] && _fe_skip=1
    local _fe="${SAVIA_TIER_FRONTEND:-${SAVIA_FRONTEND:-}}"
    [[ "$_fe_skip" == 1 ]] && _fe=""
    [[ "$_fe" == "claude" ]] && _fe="claude-code"
    if [[ -n "$_fe" && "$_fe" != "unknown" && -f "$prefs_file" ]]; then
      local _scoped
      _scoped="$(awk -v fe="$_fe" -v t="$tier" '
        /^[[:space:]]*(#|$)/ { next }
        /^[A-Za-z_][A-Za-z0-9_-]*[[:space:]]*:/ { intiers = ($0 ~ /^tiers[[:space:]]*:/); infe = 0; next }
        !intiers { next }
        /^  [A-Za-z0-9_-]+[[:space:]]*:[[:space:]]*$/ { k = $0; sub(/^  /, "", k); sub(/[[:space:]]*:.*/, "", k); infe = (k == fe); next }
        infe && $0 ~ ("^    " t "[[:space:]]*:") { v = $0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]+#.*$/, "", v); gsub(/^["\047]|["\047]$/, "", v); print v; exit }
      ' "$prefs_file" 2>/dev/null)"
      if [[ "$_fe" == "claude-code" && ! "$_scoped" =~ ^(opus|sonnet|haiku|fable|claude-.+)$ ]]; then
        _scoped=""  # not a Claude Code selector → default below
      fi
      [[ -n "$_scoped" ]] && { echo "$_scoped"; return 0; }
    fi
    # Claude Code default selectors; never the other providers' model_<tier>.
    if [[ "$_fe" == "claude-code" && "$_fe_skip" == 0 ]]; then
      case "$tier" in heavy) echo "opus" ;; mid) echo "sonnet" ;; fast) echo "haiku" ;; esac
      return 0
    fi ;;
  esac

  case "$tier" in
    heavy)
      if [[ -z "${SAVIA_MODEL_HEAVY:-}" && -f "$prefs_file" ]]; then
        export SAVIA_MODEL_HEAVY="$(_read_pref "model_heavy")"
      fi
      [[ -n "${SAVIA_MODEL_HEAVY:-}" ]] && _prefixed "${SAVIA_MODEL_HEAVY}" || echo "heavy"
      ;;
    mid)
      if [[ -z "${SAVIA_MODEL_MID:-}" && -f "$prefs_file" ]]; then
        export SAVIA_MODEL_MID="$(_read_pref "model_mid")"
      fi
      [[ -n "${SAVIA_MODEL_MID:-}" ]] && _prefixed "${SAVIA_MODEL_MID}" || echo "mid"
      ;;
    fast)
      if [[ -z "${SAVIA_MODEL_FAST:-}" && -f "$prefs_file" ]]; then
        export SAVIA_MODEL_FAST="$(_read_pref "model_fast")"
      fi
      [[ -n "${SAVIA_MODEL_FAST:-}" ]] && _prefixed "${SAVIA_MODEL_FAST}" || echo "fast"
      ;;
    opus|claude-opus-4-7|claude-opus-4-5)
      savia_resolve_model heavy
      ;;
    sonnet|claude-sonnet-4-6|claude-sonnet-4-5)
      savia_resolve_model mid
      ;;
    haiku|claude-haiku-4-5-20251001)
      savia_resolve_model fast
      ;;
    *)
      _prefixed "$tier"  # pass-through for non-tier, non-legacy names
      ;;
  esac
}
export -f savia_resolve_model

# ── Windows: jq sin CRLF (heredado por los bash hijos) ────────────────────────
# shellcheck source=lib/os-detect.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/os-detect.sh"

# ── Main (source mode) ───────────────────────────────────────────────────────
# --------------------------------------------------------------------------
# AUTONOMOUS_REVIEWER resolver (autonomous-safety.md)
#
# The reviewer is an AUTHORITY identity: it must come from the person, never
# from the workspace, which any agent can write (.claude/rules/*.local.md, the
# repo's own git config, a .env…). Only two sources count:
#   1) $SAVIA_AUTONOMOUS_REVIEWER  (the person's environment)
#   2) ~/.savia/preferences.yaml   autonomous_reviewer: ...
#      only if the file and ~/.savia are owned by the user, are not symlinks,
#      are not writable by group or others, and live outside the workspace.
#   3) "@local-user"               (sentinel: no reviewer; never an identity)
# AUTONOMOUS_REVIEWER in .claude/rules/pm-config.local.md and the workspace's
# git user.email are ignored (with a warning on stderr pointing to the fix).
# --------------------------------------------------------------------------
_savia_mode_writable_by_others() {  # $1 path → 0 if group/other can write it
  local m
  m="$(stat -c %a -- "$1" 2>/dev/null || stat -f %Lp -- "$1" 2>/dev/null)" || return 0
  [[ "$m" =~ ^[0-7]+$ ]] || return 0
  (( (8#$m & 8#022) != 0 ))
}

_savia_path_inside() {  # $1 path, $2 dir → 0 if the physical path of $1 is under $2
  local p d
  p="$(cd -P -- "$(dirname -- "$1")" 2>/dev/null && pwd -P)" || return 0  # unresolvable → treat as inside (fail-closed)
  [[ -n "$p" ]] || return 0
  p="$p/$(basename -- "$1")"
  d="$(cd -P -- "$2" 2>/dev/null && pwd -P)" || return 1
  [[ -n "$d" ]] || return 1
  [[ "$p" == "$d" || "$p" == "$d"/* ]]
}

_savia_reviewer_warn() { echo "savia-env: revisora: $*" >&2; }

savia_autonomous_reviewer() {
  if [[ -n "${SAVIA_AUTONOMOUS_REVIEWER:-}" ]]; then
    printf '%s\n' "$SAVIA_AUTONOMOUS_REVIEWER"
    return 0
  fi

  local ws; ws="$(_resolve_workspace)"
  local hint="ponla en ~/.savia/preferences.yaml (autonomous_reviewer: \"@tu-usuario\", chmod 600) o en SAVIA_AUTONOMOUS_REVIEWER"

  local local_cfg="$ws/.claude/rules/pm-config.local.md"
  if [[ -r "$local_cfg" ]] && grep -qE '^\s*AUTONOMOUS_REVIEWER\s*=\s*"?[^"[:space:]]' "$local_cfg" 2>/dev/null \
     && ! grep -qE '^\s*AUTONOMOUS_REVIEWER\s*=\s*"?@local-user"?\s*$' "$local_cfg" 2>/dev/null; then
    _savia_reviewer_warn "AUTONOMOUS_REVIEWER en .claude/rules/pm-config.local.md ya no cuenta (el workspace lo puede escribir un agente); $hint"
  fi

  local sdir="$HOME/.savia" prefs="$HOME/.savia/preferences.yaml"
  if [[ -e "$prefs" || -L "$prefs" ]]; then
    local why=""
    if [[ -L "$sdir" || -L "$prefs" ]]; then
      why="~/.savia o preferences.yaml es un enlace simbólico"
    elif _savia_path_inside "$prefs" "$ws"; then
      why="~/.savia está dentro del workspace"
    elif [[ ! -O "$sdir" || ! -O "$prefs" ]]; then
      why="~/.savia o preferences.yaml no es tuyo"
    elif _savia_mode_writable_by_others "$sdir" || _savia_mode_writable_by_others "$prefs"; then
      why="permisos: ~/.savia o preferences.yaml lo puede escribir el grupo u otros (usa chmod 700 ~/.savia y chmod 600 en el fichero)"
    elif [[ ! -r "$prefs" ]]; then
      why="preferences.yaml no se puede leer"
    fi
    if [[ -n "$why" ]]; then
      if grep -qE '^\s*autonomous_reviewer\s*:' "$prefs" 2>/dev/null; then
        _savia_reviewer_warn "autonomous_reviewer ignorado: $why"
      fi
    else
      local v
      v="$(grep -E '^\s*autonomous_reviewer\s*:' "$prefs" 2>/dev/null \
           | head -n1 \
           | sed -E 's/^[^:]*:\s*"?([^"]*)"?\s*$/\1/' \
           | tr -d '[:space:]')"
      if [[ -n "$v" ]]; then
        printf '%s\n' "$v"
        return 0
      fi
    fi
  fi

  printf '@local-user\n'
}

# ── Handback chain resolution (SE-332) ───────────────────────────────────────
# Resolves the IMMEDIATE parent of a blocked autonomous instance, per the
# escalation table in autonomous-safety.md (Handback Obligation, SE-332).
# Authority escalation is independent of model escalation and of
# AUTONOMOUS_REVIEWER (which stays as first-level fallback).
#
# Returns:
#   0 + parent name  — parent resolved (chain ends in manual by construction)
#   5               — unknown mode or unknown SAVIA_HANDBACK_PARENT: chain does NOT
#                     terminate in manual (invariant)
savia_handback_chain() {
  local modo="${1:-}"
  case "$modo" in
    overnight-sprint|code-improvement-loop|tech-research-agent)
      savia_autonomous_reviewer
      return 0
      ;;
    court-orchestrator|truth-tribunal-orchestrator|recommendation-tribunal-orchestrator)
      printf 'dev-orchestrator\n'
      return 0
      ;;
    subagent|subagente|delegado|delegate)
      # Only nodes of the chain may be declared as parent. This rejects made-up
      # names; it does not authenticate who actually invoked the subagent.
      local padre="${SAVIA_HANDBACK_PARENT:-orquestador}"
      case "$padre" in
        orquestador|dev-orchestrator|\
        overnight-sprint|code-improvement-loop|tech-research-agent|\
        court-orchestrator|truth-tribunal-orchestrator|recommendation-tribunal-orchestrator)
          printf '%s\n' "$padre"
          return 0
          ;;
      esac
      echo "savia-env: handback: SAVIA_HANDBACK_PARENT no es un nodo de la cadena de escalado (SE-332)" >&2
      return 5
      ;;
    *)
      # Unknown mode: no guaranteed manual terminal — invariant violation.
      return 5
      ;;
  esac
}

# ── Workspace .env loader ─────────────────────────────────────────────────────
# Loads $SAVIA_WORKSPACE_DIR/.env if it exists. Variables already present in the
# parent environment WIN over .env (precedence: explicit env > .env > defaults).
# This is the canonical place to declare workspace-wide flags like
# SAVIA_HEURISTIC_ENFORCE — opencode.json's "env" key is unsupported and
# Claude Code's / OpenCode's settings.json shouldn't carry workspace-specific runtime flags.
#
# P0-1: ~50 hooks source this file, and .env is gitignored and writable by any
# agent in the workspace. Only the keys below are accepted: plain configuration
# that cannot lower a guard (SAVIA_HOOK_PROFILE, *_DISABLED, *_GATE, …) nor
# hijack execution (PATH, BASH_ENV, LD_PRELOAD, PYTHONPATH, *_CMD, base URLs…).
# Anything else must come from the person's real environment.
SAVIA_DOTENV_KEYS="SAVIA_PROVIDER SAVIA_PROJECT_SLUG SAVIA_HEURISTIC_ENFORCE SAVIA_QUALITY_GATE_ADAPTIVE SAVIA_JUDGE_VERDICT_VALIDATE"
_savia_load_dotenv() {
  local envfile="$1/.env"
  [[ -f "$envfile" ]] || return 0
  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    line="${line#export }"
    [[ "$line" != *=* ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    if [[ " $SAVIA_DOTENV_KEYS " != *" $key "* ]]; then
      [[ -t 2 ]] && echo "savia-env: .env: clave '$key' ignorada (solo se aceptan: $SAVIA_DOTENV_KEYS)" >&2
      continue
    fi
    if [[ "$val" =~ ^\".*\"$ ]] || [[ "$val" =~ ^\'.*\'$ ]]; then
      val="${val:1:${#val}-2}"
    fi
    if [[ -z "$(printenv "$key" 2>/dev/null)" ]]; then
      export "$key=$val"
    fi
  done < "$envfile"
}

# ── Workspace .venv: never activated here (P0-1) ─────────────────────────────
# This file used to `source $WORKSPACE/.venv/bin/activate`. That file is
# gitignored and writable by any agent: an `exit 0` in it switched off every
# guard that sources savia-env.sh. Prepending .venv/bin to PATH is the same
# hole (a planted `jq` or `git` answers for the guard). So nothing from the
# workspace .venv is sourced or put on PATH. Python deps for hooks live in
# ~/.savia/venv (scripts/install-memory-deps.sh); a person who wants the
# workspace venv in their own shell activates it themselves.

if [[ "${BASH_SOURCE[0]}" != "${0}" ]]; then
  # Sourced from another script: export variables
  export SAVIA_WORKSPACE_DIR="${SAVIA_WORKSPACE_DIR:-$(_resolve_workspace)}"
  # Load workspace .env BEFORE provider detection so .env can influence it
  _savia_load_dotenv "$SAVIA_WORKSPACE_DIR"
  export SAVIA_PROVIDER="${SAVIA_PROVIDER:-$(_resolve_provider)}"
  export SAVIA_PROJECT_SLUG="${SAVIA_PROJECT_SLUG:-$(_resolve_project_slug)}"
  # ── Telemetry pilot defaults (SPEC-198/200, 30d window from 2026-06-13) ────
  # Defaults to 'warn' so logs are produced without blocking. Override with
  # env var or .env to disable. Promote to 'on' once telemetry data is reviewed.
  export SAVIA_QUALITY_GATE_ADAPTIVE="${SAVIA_QUALITY_GATE_ADAPTIVE:-warn}"
  export SAVIA_JUDGE_VERDICT_VALIDATE="${SAVIA_JUDGE_VERDICT_VALIDATE:-warn}"
else
  # Direct invocation: print requested value
  case "${1:-}" in
    workspace) _resolve_workspace ;;
    provider)  _resolve_provider ;;
    project)   _resolve_project_slug ;;
    reviewer)  savia_autonomous_reviewer ;;
    json)
      printf '{"workspace":"%s","provider":"%s","project":"%s","reviewer":"%s","has_hooks":%s,"has_slash_commands":%s}\n' \
        "$(_resolve_workspace)" \
        "$(_resolve_provider)" \
        "$(_resolve_project_slug)" \
        "$(savia_autonomous_reviewer)" \
        "$(savia_has_hooks && echo true || echo false)" \
        "$(savia_has_slash_commands && echo true || echo false)"
      ;;
    *)
      echo "Usage: savia-env.sh <workspace|provider|project|reviewer|json>" >&2
      exit 2
      ;;
  esac
fi

# --------------------------------------------------------------------------
# SE-346 Slice 2 — savia_model_by_uncertainty: recomendación de modelo por
# incertidumbre del surrogate (advisory; el dispatch real queda en el llamador).
# Consulta scripts/surrogate/llm-router.py --check y devuelve la recomendación
# para un tipo de tarea (routing|code|audit|report). Sin sklearn disponible →
# devuelve vacío (fail-open, nunca bloquea). CRIT-001: local.
# --------------------------------------------------------------------------
savia_model_by_uncertainty() {
  local task_type="${1:-code}"
  case "$task_type" in
    routing|code|audit|report) ;;
    *) echo "savia_model_by_uncertainty: task_type inválido '${task_type//[^[:alnum:]_-]/?}' (routing|code|audit|report)" >&2; return 2 ;;
  esac
  local ws; ws="$(_resolve_workspace)"
  local router="$ws/scripts/surrogate/llm-router.py"
  [[ -f "$router" ]] || { echo ""; return 0; }
  local py="$HOME/.savia/venv/bin/python"
  [[ -x "$py" ]] || py="$(command -v python3 || true)"
  [[ -n "$py" ]] || { echo ""; return 0; }
  "$py" -c "import sklearn, scipy" >/dev/null 2>&1 || { echo ""; return 0; }
  local out
  out=$(WORKSPACE_DIR="$ws" "$py" "$router" --check 2>/dev/null || true)
  [[ -n "$out" ]] || { echo ""; return 0; }
  printf '%s' "$out" | python3 -c "
import json, sys
task_type = sys.argv[1]
try:
    d = json.load(sys.stdin)
    r = d.get('results', {}).get(task_type, {})
    model = r.get('model', '')
    std = r.get('std', '')
    verdict = r.get('verdict', '')
    if model:
        print(f'{model}\tstd={std}\t{verdict}')
    else:
        print('')
except Exception:
    print('')" "$task_type"
}


# SE-388 C — identidad efectiva de frontend derivada en runtime.
# Precedencia: marcadores de runtime > env heredado > fallback unknown.
# Invariante: runtime frontend == doctor/probe/context effective frontend.
savia_frontend() {
  if [[ -n "${CODEX_HOME:-}" || -n "${CODEX_SANDBOX:-}" || -n "${CODEX_THREAD_ID:-}" ]]; then
    echo "codex"; return 0
  fi
  if [[ -n "${OPENCODE_PROJECT_DIR:-}" || -n "${OPENCODE_PROVIDER:-}" ]]; then
    echo "opencode"; return 0
  fi
  if [[ -n "${CLAUDECODE:-}" || -n "${CLAUDE_CODE_ENTRYPOINT:-}" ]]; then
    echo "claude"; return 0
  fi
  echo "unknown"
}
export SAVIA_FRONTEND="$(savia_frontend)"
