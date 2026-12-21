#!/usr/bin/env bash
# SPEC-141 · audit-mcp-templates.sh
# Verifies each .opencode/mcp-templates/*.jsonc.example against:
#   - Valid JSONC (strip // comments, parse as JSON)
#   - No hardcoded secrets (PATs, API keys, tokens)
#   - type in {local, remote}
#   - _savia_meta.scope declared
#   - if remote: oauth declared
#   - if command is npx: package pinned to an exact version (Enmienda A3)

set -uo pipefail

TEMPLATES_DIR="${1:-.opencode/mcp-templates}"
EXIT_CODE=0
PASS=0
FAIL=0

if [[ ! -d "$TEMPLATES_DIR" ]]; then
  echo "ERROR: $TEMPLATES_DIR not found"
  exit 1
fi

# Regex for hardcoded secrets (gh PAT, GitHub fine-grained, OpenAI, AWS).
# Built from fragments so the full literal pattern never appears on a single
# tracked line (would otherwise trigger confidentiality-scan against itself).
_US='_'
_S1='gh[ps]'"$_US"'[A-Za-z0-9]{36}'
_S2='github'"$_US"'pat'"$_US"'[A-Za-z0-9'"$_US"']{82}'
_S3='sk-[A-Za-z0-9]{48}'
_S4='AKIA[0-9A-Z]{16}'
SECRET_REGEX="(${_S1}|${_S2}|${_S3}|${_S4})"

audit_template() {
  local f="$1"
  local name
  name=$(basename "$f" .jsonc.example)
  local errors=()

  # 1. Strip // line comments (preserve :// inside URLs) and validate JSON
  local stripped
  stripped=$(python3 -c 'import sys,re; print(re.sub(r"(^|[^:])//[^\n]*", r"\1", sys.stdin.read()))' < "$f")
  if ! printf '%s' "$stripped" | jq empty 2>/dev/null; then
    errors+=("invalid JSON after stripping comments")
  fi

  # 2. Secret scan (on raw file, including comments)
  if grep -qE "$SECRET_REGEX" "$f"; then
    errors+=("hardcoded secret detected")
  fi

  # 3. Schema checks (only if JSON valid)
  if [[ ${#errors[@]} -eq 0 ]]; then
    local mcp_keys type scope oauth
    mcp_keys=$(printf '%s' "$stripped" | jq -r '.mcp | keys[]' 2>/dev/null || echo "")
    if [[ -z "$mcp_keys" ]]; then
      errors+=("no mcp.* key found")
    else
      for key in $mcp_keys; do
        type=$(printf '%s' "$stripped" | jq -r ".mcp.\"$key\".type // \"\"")
        if [[ "$type" != "local" && "$type" != "remote" ]]; then
          errors+=("$key: type must be local or remote (got: $type)")
        fi

        scope=$(printf '%s' "$stripped" | jq -r ".mcp.\"$key\"._savia_meta.scope // \"\"")
        if [[ -z "$scope" ]]; then
          errors+=("$key: _savia_meta.scope not declared")
        fi

        # Enmienda 2026-12-01 (A3): npx must run an exact version, never
        # whatever the registry serves at start time.
        local cmd0 pkg
        cmd0=$(printf '%s' "$stripped" | jq -r ".mcp.\"$key\".command[0]? // \"\"")
        if [[ "$cmd0" == "npx" ]]; then
          pkg=$(printf '%s' "$stripped" | jq -r ".mcp.\"$key\".command[1:] | map(select(startswith(\"-\") | not)) | .[0] // \"\"")
          if ! [[ "$pkg" =~ ^(@[^/@]+/)?[^/@]+@[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
            errors+=("$key: unpinned npx package '${pkg}' (use name@x.y.z)")
          fi
        fi

        if [[ "$type" == "remote" ]]; then
          oauth=$(printf '%s' "$stripped" | jq -r ".mcp.\"$key\".oauth // empty")
          if [[ -z "$oauth" ]]; then
            errors+=("$key: remote server must declare oauth (true/false)")
          fi
        fi
      done
    fi
  fi

  if [[ ${#errors[@]} -eq 0 ]]; then
    echo "PASS  $name"
    PASS=$((PASS + 1))
  else
    echo "FAIL  $name"
    for e in "${errors[@]}"; do echo "        - $e"; done
    FAIL=$((FAIL + 1))
    EXIT_CODE=1
  fi
}

echo "Auditing MCP templates in $TEMPLATES_DIR"
echo "---"
for f in "$TEMPLATES_DIR"/*.jsonc.example; do
  [[ -f "$f" ]] || continue
  audit_template "$f"
done
echo "---"
# Fallo cerrado: no auditar ninguna plantilla no es un PASS.
if [[ $((PASS + FAIL)) -eq 0 ]]; then
  echo "ERROR: no templates (*.jsonc.example) found in $TEMPLATES_DIR"
  EXIT_CODE=1
fi
echo "Result: $PASS pass, $FAIL fail"
# Cero plantillas auditadas no es un pase: sin evidencia no hay verde.
if [[ $((PASS + FAIL)) -eq 0 ]]; then
  echo "ERROR: no templates (*.jsonc.example) found in $TEMPLATES_DIR"
  EXIT_CODE=1
fi
exit $EXIT_CODE
