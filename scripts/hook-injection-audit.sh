#!/usr/bin/env bash
# hook-injection-audit.sh — SE-060 Slice 1 hook injection patterns audit.
#
# Audita .opencode/hooks/*.sh contra patrones de inyección de comandos,
# exfiltration, silent error suppression, reverse shell, redirect a
# sockets SSH, unquoted command substitutions y rm -rf no validado.
#
# Usage:
#   hook-injection-audit.sh                     # audit all hooks
#   hook-injection-audit.sh --hook-dir PATH     # custom hooks dir
#   hook-injection-audit.sh --json
#
# Exit codes:
#   0 — no findings
#   1 — findings present
#   2 — usage error
#
# Ref: SE-060, research/agentshield-20260420.md (34 hook rules)
# Safety: read-only. set -uo pipefail.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

HOOK_DIR="$PROJECT_ROOT/.claude/hooks"
JSON=0

usage() {
  cat <<EOF
Usage:
  $0 [--hook-dir PATH] [--json]

Options:
  --hook-dir PATH    Directory with hook scripts (default .claude/hooks)
  --json             JSON output

Audita patrones HOOK-01..HOOK-09 de inyección en hooks.
Ref: SE-060.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --hook-dir) HOOK_DIR="$2"; shift 2 ;;
    --json) JSON=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown arg '$1'" >&2; exit 2 ;;
  esac
done

[[ ! -d "$HOOK_DIR" ]] && { echo "ERROR: hook dir not found: $HOOK_DIR" >&2; exit 2; }

FINDINGS=()

add_finding() {
  local rule="$1" sev="$2" file="$3" line="$4" detail="$5"
  FINDINGS+=("$rule|$sev|$file|$line|$detail")
}

# Parse file-level detector exemptions (SE-060 close-loop)
# Convention: hooks whose purpose is DETECTING dangerous patterns (not executing them)
# declare themselves via a top-of-file comment:
#   # hook-audit-detector: HOOK-03,HOOK-06
# Listed rules are skipped for that file. Wildcard "ALL" skips every rule.
# Only the first 20 lines are parsed to avoid treating regex strings as exemptions.
detector_exemptions() {
  local f="$1"
  head -20 "$f" 2>/dev/null | grep -oE '# hook-audit-detector:[[:space:]]*[A-Za-z0-9_,-]+' \
    | head -1 | sed -E 's/# hook-audit-detector:[[:space:]]*//'
}

is_exempt() {
  local rules="$1" rule="$2"
  [[ -z "$rules" ]] && return 1
  [[ "$rules" == *"ALL"* ]] && return 0
  [[ ",$rules," == *",$rule,"* ]]
}

# ¿fail_closed() está definida en el fichero antes de la línea $2 y TODA definición acaba en error?
# Forma exigida: `fail_closed() {` en columna 0, última sentencia `exit 1..255` incondicional,
# sin `return` ni otro `exit`. Lo que no se puede comprobar no cuenta como cierre.
fail_closed_ok() {
  awk -v call="$2" '
    function check(body,   n, i, st, prev, rest) {
      n = split(body, st, /\n|;/)
      while (n > 0 && st[n] ~ /^[[:space:]]*$/) n--
      if (n == 0 || st[n] !~ ("^[[:space:]]*exit[[:space:]]+" code "[[:space:]]*$")) return 0
      for (i = n - 1; i > 0 && st[i] ~ /^[[:space:]]*$/; i--) ;
      if (i > 0 && st[i] ~ /(\|\||&&|\||\\)[[:space:]]*$/) return 0
      rest = body
      gsub("exit[[:space:]]+" code, "", rest)
      return rest !~ /(^|[^A-Za-z0-9_])(exit|return|exec)([^A-Za-z0-9_]|$)/
    }
    BEGIN { code = "([1-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])" }
    { line = $0; sub(/(^|[[:space:]])#.*$/, "", line) }
    line ~ /(^|[^A-Za-z0-9_])unset[[:space:]]([^;|&]*[[:space:]])?fail_closed([^A-Za-z0-9_]|$)/ { bad = 1 }
    !inside && line ~ /(^[[:space:]]*function[[:space:]]+fail_closed([^A-Za-z0-9_]|$))|(fail_closed[[:space:]]*\([[:space:]]*\))/ {
      if (line !~ /^fail_closed\(\)[[:space:]]*\{/) { bad = 1; next }
      if (NR < call) seen = 1
      sub(/^fail_closed\(\)[[:space:]]*\{/, "", line)
      if (line ~ /\}[[:space:]]*$/) { sub(/\}[[:space:]]*$/, "", line); if (!check(line)) bad = 1 }
      else { inside = 1; body = line }
      next
    }
    inside && line ~ /^\}[[:space:]]*$/ { inside = 0; if (!check(body)) bad = 1; next }
    inside { body = body "\n" line }
    END { exit !(seen && !bad && !inside) }
  ' "$1"
}

# stderr a /dev/null (literal o entrecomillado) o cerrado.
HOOK04_NULL='["'\'']?/dev/null["'\'']?'
HOOK04_STDERR='2>[[:space:]]*'"$HOOK04_NULL"'|2>&[[:space:]]*-'
# Además: append y redirección combinada con stdout. Solo cuentan seguidas de `||`:
# `command -v x >/dev/null 2>&1; then` es una condición, no un fallo tragado.
# Sin paréntesis: hook04_closed lee el cuerpo del grupo { …; } en BASH_REMATCH[2].
HOOK04_COMBINED="2>>[[:space:]]*${HOOK04_NULL}|&>>?[[:space:]]*${HOOK04_NULL}|>[[:space:]]*${HOOK04_NULL}[[:space:]]+2>&1|>&[[:space:]]*${HOOK04_NULL}"
HOOK04_QUIET="${HOOK04_STDERR}|${HOOK04_COMBINED}"

# HOOK-04: ¿la línea $2 (nº $3) del fichero $1 termina en un fallo cerrado?
hook04_closed() {
  local code='([1-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])'
  # Las mismas formas de silenciar stderr que filtra audit_hook (HOOK04_QUIET).
  local head="(${HOOK04_QUIET})[[:space:]]*\|\|[[:space:]]*" tail='[[:space:]]*(#.*)?$'
  local re_exit="${head}exit[[:space:]]+${code}${tail}"
  local re_group="${head}\{([^}]*);[[:space:]]*exit[[:space:]]+${code}[[:space:]]*;?[[:space:]]*\}${tail}"
  local re_func="${head}fail_closed([[:space:]][^|;&]*)?${tail}"
  # El cierre solo vale si la línea silencia stderr una única vez: con más, alguno queda sin cerrar.
  [[ "$2" =~ $HOOK04_QUIET ]] || return 1
  [[ "${2#*"${BASH_REMATCH[0]}"}" =~ $HOOK04_QUIET ]] && return 1
  # Ni eval ni una sustitución de órdenes (salvo la ruta del propio hook) cuentan como cierre:
  # se ejecutan antes de que el `|| exit` decida nada.
  local own='$(dirname "${BASH_SOURCE[0]}")' subst='\$\(|`'
  local rest="${2//"$own"/}"
  [[ "$rest" =~ $subst || "$rest" =~ (^|[^A-Za-z0-9_])eval([^A-Za-z0-9_]|$) ]] && return 1
  [[ "$2" =~ $re_exit ]] && return 0
  if [[ "$2" =~ $re_group ]]; then
    [[ ! "${BASH_REMATCH[2]}" =~ (^|[^A-Za-z0-9_])(exit|return)([^A-Za-z0-9_]|$) ]]
    return
  fi
  [[ "$2" =~ $re_func ]] && fail_closed_ok "$1" "$3"
}

# Audit a single hook file
audit_hook() {
  local f="$1"
  local rel=${f#$PROJECT_ROOT/}
  local exempt
  exempt=$(detector_exemptions "$f")

  # HOOK-01: eval with non-quoted variable
  if ! is_exempt "$exempt" "HOOK-01"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno content
      lineno="${ln%%:*}"
      content="${ln#*:}"
      add_finding "HOOK-01" "CRITICAL" "$rel" "$lineno" "eval with unquoted variable"
    done < <(grep -nE 'eval\s+[^"$][^|]*\$[A-Za-z_]' "$f" 2>/dev/null | head -5)
  fi

  # HOOK-02: curl POST with variable interpolation (exfil pattern)
  if ! is_exempt "$exempt" "HOOK-02"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      add_finding "HOOK-02" "HIGH" "$rel" "$lineno" "curl POST with variable interpolation (exfil pattern)"
    done < <(grep -nE 'curl.*-X[[:space:]]*POST.*\$[A-Za-z_]' "$f" 2>/dev/null | head -5)
  fi

  # HOOK-03: curl | bash or bash <(curl)
  if ! is_exempt "$exempt" "HOOK-03"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      add_finding "HOOK-03" "CRITICAL" "$rel" "$lineno" "Pipe to shell from curl/wget"
    done < <(grep -nE '(curl|wget)[^|]*\|[[:space:]]*(bash|sh)|bash[[:space:]]*<\(curl' "$f" 2>/dev/null | head -5)
  fi

  # HOOK-04: silent suppression on critical logic (|| : or || true after risky ops)
  # Heuristic: redirect to /dev/null AND failure-swallow on same line with network/eval.
  # No es silencio el fallo cerrado, solo como cierre terminal de la línea (un `|| true`, `;` o `&&`
  # posterior reabre el silencio): `|| exit N` y `|| { ...; exit N; }` (N en 1..255), o
  # `|| fail_closed ...` si el propio fichero la define y siempre termina en error (hook04_closed).
  if ! is_exempt "$exempt" "HOOK-04"; then
    local found=0
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      hook04_closed "$f" "${ln#*:}" "$lineno" && continue
      add_finding "HOOK-04" "MEDIUM" "$rel" "$lineno" "Silent error suppression on risky op"
      found=$((found + 1))
      [[ $found -ge 3 ]] && break
    done < <(grep -nE "(curl|wget|eval|source).*((${HOOK04_STDERR})[[:space:]]*(\|\||;)|(${HOOK04_COMBINED})[[:space:]]*\|\|)" "$f" 2>/dev/null)
  fi

  # HOOK-05: reverse shell pattern /dev/tcp
  if ! is_exempt "$exempt" "HOOK-05"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      add_finding "HOOK-05" "CRITICAL" "$rel" "$lineno" "Reverse shell pattern (/dev/tcp)"
    done < <(grep -nE '/dev/(tcp|udp)/' "$f" 2>/dev/null | head -3)
  fi

  # HOOK-06: sudo without -n flag (interactive prompt in hook = bad)
  if ! is_exempt "$exempt" "HOOK-06"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      local content="${ln#*:}"
      # Skip if -n flag present
      [[ "$content" == *"sudo -n"* ]] && continue
      add_finding "HOOK-06" "HIGH" "$rel" "$lineno" "sudo without -n flag"
    done < <(grep -nE '(^|[[:space:]])sudo[[:space:]]' "$f" 2>/dev/null | head -3)
  fi

  # HOOK-07: redirect to SSH/auth files
  if ! is_exempt "$exempt" "HOOK-07"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      add_finding "HOOK-07" "CRITICAL" "$rel" "$lineno" "Redirect to SSH/auth credential files"
    done < <(grep -nE '>[[:space:]]*(\$HOME|~)/\.(ssh|aws|gnupg)' "$f" 2>/dev/null | head -3)
  fi

  # HOOK-08: unquoted command substitution in critical commands
  # Pattern: `$(...)` or backticks in `rm`, `eval`, `source`, `exec` without quotes
  if ! is_exempt "$exempt" "HOOK-08"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      add_finding "HOOK-08" "HIGH" "$rel" "$lineno" "Unquoted command substitution in critical command"
    done < <(grep -nE '\b(rm|eval|source|exec)[[:space:]]+[^"]*\$\(' "$f" 2>/dev/null | head -3)
  fi

  # HOOK-09: rm -rf $VAR without validation (no prior [ -n "$VAR" ] check)
  if ! is_exempt "$exempt" "HOOK-09"; then
    while IFS= read -r ln; do
      [[ -z "$ln" ]] && continue
      local lineno="${ln%%:*}"
      local content="${ln#*:}"
      # Skip if contains obvious safe constructs
      [[ "$content" == *'"${VAR:-default}"'* ]] && continue
      add_finding "HOOK-09" "HIGH" "$rel" "$lineno" "rm with variable without validation"
    done < <(grep -nE '\brm[[:space:]]+(-[rf]+[[:space:]]+)+\$[A-Za-z_]+([^"]|$)' "$f" 2>/dev/null | head -3)
  fi
}

# Collect hook files
HOOK_FILES=()
while IFS= read -r f; do
  [[ -f "$f" ]] && HOOK_FILES+=("$f")
done < <(find "$HOOK_DIR" -maxdepth 2 -name "*.sh" -type f 2>/dev/null | sort)

for f in "${HOOK_FILES[@]}"; do
  audit_hook "$f"
done

count_sev() {
  local s="$1" c=0
  for f in "${FINDINGS[@]}"; do
    [[ "$f" == *"|$s|"* ]] && c=$((c + 1))
  done
  echo "$c"
}

CRIT=$(count_sev "CRITICAL")
HIGH=$(count_sev "HIGH")
MED=$(count_sev "MEDIUM")

EXIT_CODE=0
[[ ${#FINDINGS[@]} -gt 0 ]] && EXIT_CODE=1

if [[ "$JSON" -eq 1 ]]; then
  findings_json=""
  for f in "${FINDINGS[@]}"; do
    IFS='|' read -r rule sev file line detail <<< "$f"
    detail_esc=$(echo "$detail" | sed 's/"/\\"/g')
    findings_json+="{\"rule\":\"$rule\",\"severity\":\"$sev\",\"file\":\"$file\",\"line\":$line,\"detail\":\"$detail_esc\"},"
  done
  findings_json="[${findings_json%,}]"
  cat <<JSON
{"verdict":"$([ $EXIT_CODE -eq 0 ] && echo PASS || echo FAIL)","hooks_audited":${#HOOK_FILES[@]},"findings_count":${#FINDINGS[@]},"critical":$CRIT,"high":$HIGH,"medium":$MED,"findings":$findings_json}
JSON
else
  echo "=== SE-060 Hook Injection Audit ==="
  echo ""
  echo "Hooks audited:   ${#HOOK_FILES[@]}"
  echo "Findings:        ${#FINDINGS[@]} (crit=$CRIT high=$HIGH med=$MED)"
  echo ""
  if [[ ${#FINDINGS[@]} -gt 0 ]]; then
    echo "Findings:"
    for f in "${FINDINGS[@]}"; do
      IFS='|' read -r rule sev file line detail <<< "$f"
      printf "  [%s] %-9s %s:%s\n" "$rule" "$sev" "$file" "$line"
      printf "            %s\n" "$detail"
    done
    echo ""
  fi
  echo "VERDICT: $([ $EXIT_CODE -eq 0 ] && echo PASS || echo FAIL)"
fi

exit $EXIT_CODE
