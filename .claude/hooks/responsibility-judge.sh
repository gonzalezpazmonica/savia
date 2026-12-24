#!/usr/bin/env bash
# responsibility-judge.sh — SPEC-043 Layer 1: deterministic shortcut detector
# Tier: standard (Layer 1 regex, zero latency)
# PreToolUse on Edit|Write — intercepts BEFORE shortcuts are written
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

[[ "${RESPONSIBILITY_JUDGE_ENABLED:-true}" == "false" ]] && exit 0

source "$LIB_DIR/analysis-deadline.sh" 2>/dev/null || { echo "RESPONSIBILITY JUDGE: falta lib/analysis-deadline.sh; bloqueado sin evaluar." >&2; exit 2; }
savia_deadline "${BASH_SOURCE[0]}" "responsibility-judge"

# Read hook input from stdin
savia_read_input 3 "responsibility-judge"
[[ -z "$INPUT" ]] && exit 0

# Extract file path and content from hook JSON
FILE_PATH=$(echo "$INPUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
p = d.get('tool_input', {}) if isinstance(d, dict) else None
if not isinstance(p, dict): sys.exit(1)
sys.stdout.buffer.write(str(p.get('file_path', p.get('path', ''))).encode('utf-8', 'replace'))
" 2>/dev/null) || { echo "RESPONSIBILITY JUDGE: no se pudo leer la entrada del hook; bloqueado." >&2; exit 2; }
[[ -z "$FILE_PATH" ]] && exit 0

CONTENT=$(echo "$INPUT" | python3 -c "
import sys, json
try:
    d = json.load(sys.stdin)
    p = d.get('tool_input', {})
    c = p.get('content', p.get('new_string', ''))
    # Lista: su texto y sus cadenas, una por linea. Otro tipo no nulo: sale con error y bloquea.
    c = '\n'.join([str(c)] + [x for x in c if isinstance(x, str)]) if isinstance(c, list) else '' if c is None else c if isinstance(c, str) else sys.exit(1)
except (ValueError, AttributeError):
    c = ''
# Texto entero; una pareja suplente suelta se sustituye en vez de abortar la extraccion.
sys.stdout.buffer.write(c.encode('utf-8', 'replace'))
" 2>/dev/null) || { echo "RESPONSIBILITY JUDGE: no se puede leer entero $FILE_PATH; bloqueado." >&2; exit 2; }
[[ -z "$CONTENT" ]] && exit 0

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
AUDIT_LOG="$PROJECT_DIR/output/responsibility-judge.jsonl"
mkdir -p "$(dirname "$AUDIT_LOG")" 2>/dev/null
TS=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# Self-test exclusion: tests OF the judge contain shortcut patterns as data
if echo "$FILE_PATH" | grep -qiE 'test-responsibility-judge'; then
  exit 0
fi

# Documentation exclusion: DOMAIN.md (Clara Philosophy) and propuestas/ are design docs, not code
if echo "$FILE_PATH" | grep -qiE '(DOMAIN\.md|/propuestas/)'; then
  exit 0
fi

PATTERN=""
DETAIL=""

# S-01: Threshold/limit lowered in test or config
if < <(echo "$CONTENT") grep -qiE \
  '(min_accuracy|accuracy_threshold|coverage_min|threshold)\s*[=:]\s*[0-9]*\.?[0-9]+'; then
  if echo "$FILE_PATH" | grep -qiE '(test|spec|config|bats|eval)'; then
    PATTERN="S-01"
    DETAIL="Threshold change in test/config file"
  fi
fi

# S-02: Test skipped or disabled
if [[ -z "$PATTERN" ]]; then
  if < <(echo "$CONTENT") grep -qiE \
    '(^\s*@Ignore|^\s*@Disabled|^\s*pytest\.mark\.skip|^\s*\.skip\(|^\s*xtest\b|^\s*xit\b|^\s*\[Skip\]|\[skip-bats\])'; then
    PATTERN="S-02"
    DETAIL="Test skip/disable annotation added"
  fi
fi

# S-03: Empty error handler
if [[ -z "$PATTERN" ]]; then
  if < <(echo "$CONTENT") grep -qiE \
    '(catch\s*\{\s*\}|except:\s*pass|except\s+Exception.*pass|catch\s*\(.*\)\s*\{\s*\})'; then
    PATTERN="S-03"
    DETAIL="Empty error handler (swallowing errors)"
  fi
fi

# S-04: Quality gate bypass
if [[ -z "$PATTERN" ]]; then
  if < <(echo "$CONTENT") grep -qiE \
    '(--no-verify|--no-check|--skip-tests|--force-merge|\[skip-bats\]|--no-lint)'; then
    PATTERN="S-04"
    DETAIL="Quality gate bypass flag"
  fi
fi

# S-05: Coverage threshold reduced
if [[ -z "$PATTERN" ]]; then
  if < <(echo "$CONTENT") grep -qiE \
    '(coverage_min|min_percent|min_coverage)\s*[=:]\s*[0-9]+' ; then
    if echo "$FILE_PATH" | grep -qiE '(config|setting|pm-config)'; then
      PATTERN="S-05"
      DETAIL="Coverage threshold change in config"
    fi
  fi
fi

# S-06: TODO(#65) without ticket reference — SE-065 i18n fix 2026-04-24
# Case-sensitive uppercase match (code-comment convention) + markdown/docs exemption.
# Spanish prose uses common words (e.g. "todo"=everything) that match the sequence
# when grep is case-insensitive. Uppercase-only + file-type narrowing removes the
# false positive without weakening real shortcut detection.
# Line by line over the whole content: a ticket on one line does not exempt another line.
if [[ -z "$PATTERN" ]]; then
  # Skip markdown/docs: prose legitimately uses words matching these sequences.
  if ! echo "$FILE_PATH" | grep -qiE '\.(md|mdx|txt|rst)$|CHANGELOG\.d/|/docs/'; then
    # Drop -i flag: code convention is uppercase only.
    if grep -qE '\b(TODO|FIXME|HACK)\b' \
       < <(printf '%s\n' "$CONTENT" | grep -avE '\b(TODO|FIXME|HACK)\s*[\(\[]\s*(AB#|@|#[0-9])'); then
      PATTERN="S-06"
      DETAIL="TODO/FIXME without ticket reference"
    fi
  fi
fi

# No pattern matched → pass
if [[ -z "$PATTERN" ]]; then
  exit 0
fi

# Pattern matched → log and block
echo "{\"ts\":\"$TS\",\"file\":\"$FILE_PATH\",\"pattern\":\"$PATTERN\",\"detail\":\"$DETAIL\",\"action\":\"BLOCKED\"}" \
  >> "$AUDIT_LOG" 2>/dev/null

cat >&2 <<EOF
RESPONSIBILITY JUDGE: Shortcut detected ($PATTERN — $DETAIL)
File: $FILE_PATH

Investigate WHY the failure occurs before changing acceptance criteria.
To proceed, convince the judge: explain WHY this is root-cause, not a shortcut.
EOF

exit 2
