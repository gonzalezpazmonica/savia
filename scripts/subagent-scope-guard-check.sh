#!/usr/bin/env bash
# subagent-scope-guard-check.sh — SE-146: comprueba el bloque
# `## Subagent Scope Guard` de las skills de mayor criticidad.
#
# Uso:
#   subagent-scope-guard-check.sh                 # las 8 skills de SE-146
#   subagent-scope-guard-check.sh FICHERO [...]   # SKILL.md concretos
#
# Cada fichero debe: existir; tener como primer heading tras el frontmatter
# `## Subagent Scope Guard`; nombrar DONE, DONE_WITH_CONCERNS y BLOCKED en
# ese bloque; y no pasar de 150 líneas (Rule 11).
# Salida: 0 ok | 1 algún fichero incumple.
# Ref: docs/specs/SE-146-subagent-stop-gate.spec.md
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh"
GUARDED=(spec-driven-development adversarial-security overnight-sprint
  code-improvement-loop tdd-vertical-slices dag-scheduling
  consensus-validation verification-lattice)

first_heading() {
  awk 'NR==1 && /^---$/ {fm=1; next} fm && /^---$/ {fm=0; next} !fm && /^#/ {print; exit}' "$1"
}

guard_body() {
  awk '/^## Subagent Scope Guard/{f=1;next} /^#/{f=0} f' "$1" | tr '\n' ' '
}

check_guard() {
  local f="$1" body state
  [[ -f "$f" ]] || { echo "falta $f"; return 1; }
  [[ "$(first_heading "$f")" == "## Subagent Scope Guard" ]] \
    || { echo "el guard no es el primer heading: $f"; return 1; }
  body="$(guard_body "$f")"
  for state in DONE DONE_WITH_CONCERNS BLOCKED; do
    [[ "$body" == *"$state"* ]] || { echo "sin estado $state: $f"; return 1; }
  done
  local lines
  lines="$(wc -l < "$f")"; lines="${lines//[[:space:]]/}"
  require_uint lines "$lines" 999999 1
  [[ "$lines" -le 150 ]] || { echo "más de 150 líneas: $f"; return 1; }
}

files=("$@")
if [[ ${#files[@]} -eq 0 ]]; then
  for s in "${GUARDED[@]}"; do files+=("$ROOT/.claude/skills/$s/SKILL.md"); done
fi

rc=0
for f in "${files[@]}"; do
  check_guard "$f" || rc=1
done
exit "$rc"
