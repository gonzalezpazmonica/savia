#!/bin/bash
# memory-extract-lib.sh — Shared functions for memory extraction hooks
# Used by: stop-memory-extract.sh

MIN_LENGTH=${MIN_LENGTH:-50}

# Confidentiality filter (fail-closed): returns 0 when text is SENSITIVE.
# Covers secrets/credentials, token-bearing or session URLs, personal paths.
is_sensitive_text() {
  local text="$1"
  printf '%s' "$text" | grep -qiE \
    '(password|passwd|passphrase|secret|credential|api[_-]?key|access[_-]?key|private[_-]?key|bearer |authorization:|token|BEGIN [A-Z ]*PRIVATE KEY)' && return 0
  printf '%s' "$text" | grep -qE \
    '(ghp_|gho_|ghs_|github_pat_|glpat-|xox[abps]-|AKIA[0-9A-Z]{8,}|sk-[A-Za-z0-9_-]{12,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,})' && return 0  # patrón de detección de credenciales (detector, no un secreto)
  printf '%s' "$text" | grep -qiE \
    '(https?://[^ ]*(/sessions?/|[?&;](sig|key|auth|code|sid|session[_-]?id)=)|session[_-]?id)' && return 0
  printf '%s' "$text" | grep -qE \
    '(/home/[^/ ]+|/Users/[^/ ]+|[A-Za-z]:\\Users\\|~/\.[a-z])' && return 0
  return 1
}

# Quality gate: reject short, duplicate, or PII-containing items
passes_quality_gate() {
  local text="$1"
  local memory_dir="$2"
  [[ ${#text} -lt $MIN_LENGTH ]] && return 1
  is_sensitive_text "$text" && return 1
  echo "$text" | grep -qE '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' && return 1
  local check="${text:0:40}"
  # Check only previously saved session_* files (not session-hot.md source)
  grep -rqF "$check" "$memory_dir"/session_*.md 2>/dev/null && return 1
  return 0
}

# Register a memory file in MEMORY.md index
register_in_index() {
  local memory_md="$1" filename="$2" title="$3" desc="$4"
  [[ -L "$memory_md" ]] && return 1
  is_sensitive_text "$title $desc" && return 1
  [[ ! -f "$memory_md" ]] && touch "$memory_md"
  local lines
  lines=$(wc -l < "$memory_md")
  [[ "$lines" -ge 195 ]] && return 0
  grep -qF "$filename" "$memory_md" 2>/dev/null && return 0
  echo "- [$title]($filename) — ${desc:0:80}" >> "$memory_md"
}

# Save a memory file with frontmatter and register in index
# Sets ITEMS_SAVED++ (caller must declare ITEMS_SAVED)
save_memory_file() {
  local memory_dir="$1" memory_md="$2"
  local filename="$3" name="$4" desc="$5" type="$6" content="$7"
  # Safe write: private dir, no symlinks, atomic (temp file + rename).
  [[ -L "$memory_dir" || -L "$memory_dir/$filename" ]] && return 1
  local tmp
  tmp=$(umask 077; mktemp "$memory_dir/.extract.XXXXXX") || return 1
  cat > "$tmp" << MEMEOF
---
name: $name
description: $desc
type: $type
---

$content

**Why:** Extracted automatically at session stop (SPEC-013v2).
**How to apply:** Review and incorporate if still relevant.
MEMEOF
  if ! mv -fT "$tmp" "$memory_dir/$filename"; then rm -f "$tmp"; return 1; fi
  register_in_index "$memory_md" "$filename" "$name" "$desc"
  ITEMS_SAVED=$((ITEMS_SAVED + 1))
}
