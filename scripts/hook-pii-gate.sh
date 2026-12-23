#!/bin/bash
# hook-pii-gate.sh — PII Quality Gate Pre-Commit Hook
# Blocks commits with PII patterns: email, phone, DNI/NIE, IBAN, IP, API keys

[[ "$PII_CHECK_ENABLED" != "true" ]] && exit 0

FINDINGS_FILE=$(mktemp)
echo "0" > "$FINDINGS_FILE"
trap 'rm -f "$FINDINGS_FILE"' EXIT
RED='\033[0;31m' YELLOW='\033[1;33m' GREEN='\033[0;32m' NC='\033[0m'

log_finding() {
    local count; count=$(cat "$FINDINGS_FILE"); echo $((count + 1)) > "$FINDINGS_FILE"
    printf "%b[%d] %s:%d — %s%b\n" "$RED" "$((count + 1))" "$1" "$2" "$3" "$NC"
}

should_skip_file() {
    [[ "$1" =~ \.(png|jpg|gif|zip|tar|gz|exe|dll|so|dylib)$ ]] && return 0
    git check-ignore -q "$1" 2>/dev/null && return 0
    [[ "$1" =~ (node_modules|\.git|\.min\.|dist/|build/) ]] && return 0
    return 1
}

check_pii() {
    local file=$1 content=$2

    # Email addresses. Solo se excluyen direcciones de prueba completas
    # (dominios reservados), no proveedores enteros; se filtra la coincidencia,
    # no la línea, para que un correo real junto a uno de ejemplo se detecte.
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "Email"
    done < <(grep -noE '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' <<< "$content" | \
        grep -viE '@(example\.(com|org|net)|test\.com|localhost)$|^[0-9]+:noreply@anthropic\.com$|^[0-9]+:git@(github\.com|gitlab\.com|bitbucket\.org)$' || true)

    # Phone: internacional (+CC / 00CC); nacional de 9 dígitos con separadores
    # (3-3-3, 3-2-2-2, 2-3-2-2); y 9 dígitos seguidos solo con contexto de
    # teléfono en la línea (un entero suelto como 734003200 es un tamaño o un id).
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "Phone"
    done < <({
        grep -noE '(^|[^0-9A-Za-z.-])((\+|00)[0-9]{1,3}[ .-]?\(?[0-9]{2,3}\)?([ .-]?[0-9]{2,4}){2,3}|[6-9][0-9]{2}[ .-][0-9]{3}[ .-][0-9]{3}|[6-9][0-9]{2}[ .-][0-9]{2}[ .-][0-9]{2}[ .-][0-9]{2}|[6-9][0-9][ .-][0-9]{3}[ .-][0-9]{2}[ .-][0-9]{2})([^0-9]|$)' <<< "$content"
        grep -noiE '(tel|tlf|phone|m.vil|mobile|fax|whatsapp)[^0-9]{0,15}[6-9][0-9]{8}([^0-9]|$)' <<< "$content"
    } | sort -un -t: -k1,1 || true)

    # DNI/NIE: 8 digits + letter or X/Y/Z + 7 digits + letter
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "DNI/NIE"
    done < <(grep -nE '[0-9]{8}[A-Z]|[XYZ][0-9]{7}[A-Z]' <<< "$content" || true)

    # Private IPs: 10.x, 192.168.x, 172.16-31.x
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "Private-IP"
    done < <(grep -nE '(10\.[0-9]+\.[0-9]+\.[0-9]+|192\.168\.[0-9]+\.[0-9]+|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]+\.[0-9]+)' <<< "$content" || true)

    # API keys: AKIA*, AIza*, ghp_*
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "API-Key"
    done < <(grep -nE '(sk-[a-zA-Z0-9]{20,}|pk-[a-zA-Z0-9]{20,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|ghp_[A-Za-z0-9]{36})' <<< "$content" | \
        grep -v 'PLACEHOLDER\|sk-\*\|pk-\*' || true)

    # IBAN: 2-letter country + 2 check digits + context
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "IBAN"
    done < <(grep -nE '[A-Z]{2}[0-9]{2}[A-Z0-9]{1,30}' <<< "$content" | grep -iE 'iban|account|es[0-9]{20}' || true)

    # Company forms: S.L., S.A., Ltd, GmbH, Inc, etc.
    while IFS=: read -r line_num _; do
        [[ -n "$line_num" ]] && log_finding "$file" "$line_num" "Company"
    done < <(grep -nE '\b[A-Z][a-zA-Z0-9 ]+(S\.L\.|S\.A\.|Ltd|GmbH|Inc|AG)\b' <<< "$content" || true)
}

# Normalizador (SPEC-193 capa A): quita caracteres invisibles y aplica NFKC.
# Se escanea el original y la forma normalizada; si no se puede normalizar, bloquea.
NORMALIZE_SCRIPT="${PII_NORMALIZE_SCRIPT:-$(dirname "${BASH_SOURCE[0]}")/context-sanitize/normalize.py}"

normalize_content() {
    NORMALIZE_SCRIPT="$NORMALIZE_SCRIPT" python3 -I -c '
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("normalize", os.environ["NORMALIZE_SCRIPT"])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
text = sys.stdin.buffer.read().decode("utf-8", errors="replace")
sys.stdout.write(mod.normalize(text)["normalized"])
'
}

fail_closed() {
    printf "%b❌ PII gate: %s — bloqueado (fail-closed)%b\n" "$RED" "$1" "$NC"
    exit 2
}

# Main
printf "\n%b🔐 PII Quality Gate%b\n" "$YELLOW" "$NC"

# Nombres con NUL (-z): un salto de línea en el nombre no parte la lista
staged_list=$(mktemp)
trap 'rm -f "$FINDINGS_FILE" "$staged_list"' EXIT
git diff --cached --name-only -z --diff-filter=ACMRT> "$staged_list" 2>/dev/null \
    || fail_closed "git diff --cached falló"
[[ -s "$staged_list" ]] || { printf "%b✅ No staged files%b\n\n" "$GREEN" "$NC"; exit 0; }

while IFS= read -r -d '' file; do
    [[ -z "$file" ]] && continue
    should_skip_file "$file" && continue
    # Modo en el índice: un gitlink (160000, puntero de submódulo) es un commit
    # de otro repo, no un blob; no hay contenido que escanear. Cualquier otro
    # modo se lee y, si el blob no se puede leer, se bloquea.
    entry=$(git --literal-pathspecs ls-files -s -- "$file" 2>/dev/null) \
        || fail_closed "no se pudo leer el índice"
    [[ "${entry%% *}" == "160000" ]] && continue
    content=$(git show ":$file" 2>/dev/null) || fail_closed "no se pudo leer el blob staged"
    [[ -z "$content" ]] && continue
    check_pii "$file" "$content"
    normalized=$(normalize_content <<< "$content") || fail_closed "no se pudo normalizar"
    [[ "$normalized" != "$content" ]] && check_pii "$file" "$normalized"
done < "$staged_list"

TOTAL=$(cat "$FINDINGS_FILE")
if [[ "$TOTAL" -gt 0 ]]; then
    printf "\n%b❌ PII detected: %d finding(s)%b\n" "$RED" "$TOTAL" "$NC"
    printf "%bOverride: SKIP_PII_CHECK=1 git commit%b\n\n" "$RED" "$NC"
    exit 1
fi

printf "%b✅ No PII patterns detected%b\n\n" "$GREEN" "$NC"
exit 0
