#!/usr/bin/env bash
set -uo pipefail
# confidentiality-scan.sh — Scan for PII, credentials, real project names.
# Exit 0 = clean, Exit 1 = violations, Exit 2 = error
# Usage: [--staged|--pr|--full-repo] [--blocklist <file>]
#   --staged:    scan staged changes only (pre-commit)
#   --pr:        scan PR diff vs origin/main
#   --full-repo: scan ALL tracked file contents (periodic audit)
#   --blocklist: path to dynamically generated blocklist
# SE-453: la última línea de stdout es `gate-result: {...}` (clean|findings|unknown). Un diff que git
# no pudo calcular (p. ej. sin origin/main) o una blocklist pedida que no se pudo leer es un hueco,
# nunca «No content to scan»/CLEAN. Códigos sin renumerar: con hueco y sin violaciones sale 0
# (D3: ciclo de aviso, registrado en output/unmeasured-gates.jsonl); SAVIA_GATE_UNKNOWN=block ⇒ 2.
#
# --pr-base <commit> [--repo <dir>] [--blocklist <fichero>] — SE-501 (antes confidentiality-pr-scan.sh):
#   escanea el diff de la PR con el escáner de la BASE. El escáner, el generador de la blocklist, la lista
#   estática de términos vetados, la allowlist, gate-result y el .gitignore se extraen del commit base a un
#   directorio aparte. Nada del checkout de la PR entra en la blocklist: ni projects/ ni CLAUDE.local.md (una
#   PR puede versionarlos con add -f y meter un patrón que rompa el regex). La blocklist se genera en la base
#   y, si sale vacía, FAIL. El diff sale del repositorio de la PR vía GIT_DIR. Una PR que modifica el escáner
#   no se audita con su versión modificada. --repo: checkout de la PR (por defecto, la raíz de este script);
#   la CI ejecuta una copia de este script tomada de la base, fuera del checkout, y pasa --repo.
#   Veredicto: solo «gate-result: {"result":"clean"…}» con código 0 da PASS (exit 0). findings, unknown,
#   salida sin gate-result o código ≠ 0: FAIL (exit 1). Error de entorno: exit 2. Fail-closed.

# pr_base_scan — se resuelve antes de cargar nada junto al script: la copia de la CI vive fuera del checkout.
pr_base_scan() {
  local root base="" blocklist="" gitdir f x out rc res
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --pr-base) base="${2:-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
      --repo) root="$(cd "${2:-}" && pwd)" || exit 2; shift $(( $# > 1 ? 2 : 1 )) ;;
      --blocklist) blocklist="${2:-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
      *) echo "confidentiality-scan --pr-base: argumento desconocido: $1" >&2; exit 2 ;;
    esac
  done
  [[ -n "$base" ]] || { echo "confidentiality-scan: falta el commit de --pr-base" >&2; exit 2; }
  # GIT_DIR y compañía mandan sobre -C: el diff escaneado sería el de otro repo.
  for f in $(compgen -e GIT_); do unset "$f"; done
  git -C "$root" cat-file -e "$base^{commit}" 2>/dev/null || { echo "FAIL: commit base desconocido: $base" >&2; exit 2; }
  gitdir=$(git -C "$root" rev-parse --absolute-git-dir) || exit 2
  # Código del escáner que se toma de la base. Sin cualquiera de los obligatorios: FAIL (no se escanea con nada).
  local required=(scripts/confidentiality-scan.sh .claude/hooks/lib/gate-result.sh scripts/generate-blocklist.sh
    scripts/confidentiality-blocklist.txt)
  local optional=(scripts/confidentiality-allowlist.txt .gitignore)
  x=$(mktemp -d) || exit 2
  # shellcheck disable=SC2064  # $x se fija ahora, a propósito
  trap "rm -rf '$x'" EXIT
  for f in "${required[@]}" "${optional[@]}"; do
    if git -C "$root" cat-file -e "$base:$f" 2>/dev/null; then
      mkdir -p "$x/$(dirname "$f")" && git -C "$root" show "$base:$f" > "$x/$f" || exit 2
    elif [[ " ${required[*]} " == *" $f "* ]]; then
      echo "FAIL: la base no tiene $f; no hay escáner de confianza" >&2; exit 1
    fi
  done
  # Blocklist: la indicada con --blocklist o la que genera la base dentro de $x. Vacía o ilegible: FAIL.
  if [[ -z "$blocklist" ]]; then
    blocklist="$x/blocklist.txt"
    bash "$x/scripts/generate-blocklist.sh" > "$blocklist" 2>/dev/null \
      || { echo "FAIL: el generador de la blocklist de la base falló" >&2; exit 1; }
    # La lista estática de la base entra siempre, también si el generador de la base no la emite
    # (hasta la rev-1472 la perdía en un subshell y la blocklist de la CI salía vacía).
    grep -vE '^(#|[[:space:]]*$)' "$x/scripts/confidentiality-blocklist.txt" >> "$blocklist"
  fi
  if [[ ! -r "$blocklist" ]] || ! grep -qvE '^(#|[[:space:]]*$)' "$blocklist"; then
    echo "FAIL: blocklist vacía o ilegible; el check 1 no evaluaría nada" >&2; exit 1
  fi
  out=$(GIT_DIR="$gitdir" GIT_WORK_TREE="$root" SAVIA_GATE_UNKNOWN=block \
    bash "$x/scripts/confidentiality-scan.sh" --pr --blocklist "$blocklist" 2>&1)
  rc=$?
  printf '%s\n' "$out"
  res=$(printf '%s\n' "$out" | grep -E '^gate-result: ' | tail -1 | sed 's/^gate-result: //' \
    | python3 -c 'import json,sys
try: print(json.loads(sys.stdin.read()).get("result",""))
except Exception: print("")' 2>/dev/null)
  echo "escáner: base ${base:0:12} · resultado: ${res:-sin gate-result} · código: $rc"
  if [[ "$res" == clean && $rc -eq 0 ]]; then echo "Confidentiality scan (PR): PASS"; exit 0; fi
  echo "Confidentiality scan (PR): FAIL"
  exit 1
}
for _a in "$@"; do [[ "$_a" == --pr-base ]] && pr_base_scan "$@"; done
unset _a

# Con --text el diff trae el contenido crudo de los binarios. tr quita los NUL (mawk corta la línea
# en el NUL) y todo grep va con -a: sin él, GNU grep calla lo que sigue a un NUL o la línea con un
# byte inválido, y un binario o un \xff junto al dato vetado daban CLEAN (rev-1472 C-P1-1).
grep() { command grep -a "$@"; }
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# En un checkout se ignoran las GIT_* heredadas (mandan sobre el cwd). La copia que --pr-base
# ejecuta fuera de un checkout conserva las que recibe de él. El índice temporal del propio
# repo (commit -a o de rutas sueltas) se respeta: es lo que va en el commit.
if [[ -e "$ROOT_DIR/.git" ]]; then
  _idx="${GIT_INDEX_FILE:-}"
  for _v in $(compgen -e GIT_); do unset "$_v"; done
  if [[ -n "$_idx" ]]; then
    [[ "$_idx" == /* ]] || _idx="$ROOT_DIR/$_idx"
    _gd="$(git -C "$ROOT_DIR" rev-parse --absolute-git-dir 2>/dev/null)" \
      && [[ "$(dirname "$_idx")" -ef "$_gd" ]] && export GIT_INDEX_FILE="$_idx"
  fi
fi
ALLOWLIST="$ROOT_DIR/scripts/confidentiality-allowlist.txt"
FAILS=0; WARNS=0; MODE="--staged"; DYN_BLOCKLIST=""
# shellcheck source=../.claude/hooks/lib/gate-result.sh
source "$SCRIPT_DIR/../.claude/hooks/lib/gate-result.sh"
GAPS=()
add_gap() { [[ " ${GAPS[*]} " == *" $1 "* ]] || GAPS+=("$1"); }

# finish — resultado del contrato SE-453 y exit code (sin renumerar).
finish() {
  local result="clean" rc=0
  if [ "$FAILS" -gt 0 ]; then result="findings"; rc=1
  elif [ "${#GAPS[@]}" -gt 0 ]; then
    result="unknown"
    GATE_UNMEASURED_ROOT="$ROOT_DIR" gate_unmeasured_record "confidentiality-scan" "${GAPS[0]#*:}"
    echo "WARN: escaneo incompleto (resultado desconocido): ${GAPS[*]}"
    [ "${SAVIA_GATE_UNKNOWN:-warn}" = "block" ] && rc=2
  fi
  gate_result_emit "$result" "${GAPS[@]}"
  exit "$rc"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --staged|--pr|--full-repo) MODE="$1"; shift ;;
    --blocklist) DYN_BLOCKLIST="$2"; shift 2 ;;
    *) shift ;;
  esac
done

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Confidentiality Scanner"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# Ficheros autorreferentes (contienen los patrones que el escáner busca). SE-501 (seguimiento de #1472):
# rutas EXACTAS desde la raíz del repo; una entrada que acaba en «/» es un directorio anclado en la raíz.
# Antes era un regex de subcadenas sobre la línea «diff --git»: «tests/» saltaba cualquier ruta que lo
# contuviera (p. ej. docs/x-tests/…) y «confidentiality-scan.sh» saltaba también «…/confidentiality-scan.sh.md».
# Un nombre que contiene una ruta excluida ya no se salta. Sin comodines: solo [A-Za-z0-9._/-]
# (set -f: una entrada con «*» llega literal a exclude_re y se rechaza, no se expande contra el cwd).
set -f
EXCLUDE_PATHS=(
  scripts/confidentiality-scan.sh scripts/confidentiality-check.sh scripts/confidentiality-sign.sh
  scripts/confidentiality-blocklist.txt scripts/confidentiality-allowlist.txt scripts/generate-blocklist.sh
  .github/workflows/confidentiality-gate.yml
  docs/rules/domain/security-check-patterns.md docs/rules/domain/pii-sanitization.md
  docs/rules/domain/community-protocol.md docs/rules/domain/messaging-subject-safety.md
  docs/rules/domain/managed-agents-patterns.md docs/rules/domain/savia-shield-opencode.md
  .claude/agents/confidentiality-auditor.md .opencode/agents/confidentiality-auditor.md
  .claude/agents/security-guardian.md .opencode/agents/security-guardian.md
  .claude/commands/credential-scan.md
  .claude/hooks/block-credential-leak.sh .claude/hooks/agent-hook-premerge.sh
  .claude/skills/company-messaging/references/confidentiality-strategies.md
  .claude/skills/pentesting/
  scripts/contribute.sh scripts/credential-proxy.sh scripts/session-event-log.sh
  scripts/hook-multihandler-baseline.sh scripts/test-stress-hooks.sh
  # OpenCode: catálogos de patrones de los guards TS y sus tests
  .opencode/plugins/lib/credential-patterns.ts .opencode/plugins/lib/injection-patterns.ts
  .opencode/plugins/lib/leakage-patterns.ts .opencode/plugins/lib/sovereignty-patterns.ts
  .opencode/plugins/__tests__/
  docs/propuestas/SPEC-OC-01-savia-shield-opencode-adaptation.md
  docs/propuestas/SPEC-142-pretooluse-input-modification.md
  tests/
)
set +f
# exclude_re — regex ERE anclado ^(…)$ con las rutas de EXCLUDE_PATHS. Una entrada con otro carácter
# es un error de configuración: exit 2 (no se escanea con una lista que no se entiende).
exclude_re() {
  local p out=""
  for p in "${EXCLUDE_PATHS[@]}"; do
    [[ "$p" =~ ^[A-Za-z0-9._/-]+$ && "$p" != /* && "$p" != *..* ]] \
      || { echo "ERROR: entrada de EXCLUDE_PATHS no válida: $p" >&2; exit 2; }
    p=${p//./[.]}
    [[ "$p" == */ ]] && p="$p.*"
    out+="${out:+|}$p"
  done
  printf '^(%s)$' "$out"
}
EXCLUDE_RE=$(exclude_re) || exit 2

# drop_excluded — quita del diff los ficheros de EXCLUDE_PATHS. La ruta sale de la cabecera «+++ b/<ruta>»
# (solo antes del primer @@: dentro de un hunk, «+++ x» es contenido) y se compara entera. Una ruta citada
# por git ("…" con escapes) no coincide con ninguna entrada: se escanea (fail-closed).
drop_excluded() {
  EXC="$EXCLUDE_RE" awk '
    /^diff --git /{skip=0; hdr=1; print; next}
    hdr && /^\+\+\+ /{p=substr($0,5); sub(/\t$/,"",p); if (sub(/^b\//,"",p) && p ~ ENVIRON["EXC"]) skip=1}
    hdr && /^@@/{hdr=0}
    !skip{print}'
}

get_lines() {
  cd "$ROOT_DIR" || exit 2
  case "$MODE" in
    --staged)
      git diff --text --cached --diff-filter=ACMR -U0 | tr -d '\000' | drop_excluded \
        | grep "^+" | grep -v "^+++"
      ;;
    --pr)
      git diff --text origin/main...HEAD --diff-filter=ACMR -U0 | tr -d '\000' | drop_excluded \
        | grep "^+" | grep -v "^+++"
      ;;
    --full-repo)
      # Scan ALL content of ALL tracked files (excluding self-referencing ones)
      git ls-files \
        | grep -vE "$EXCLUDE_RE" \
        | while IFS= read -r f; do
            [ -f "$f" ] && sed "s/^/+/" "$f"
          done
      ;;
  esac
}

# changed_files — ficheros añadidos o modificados del modo actual (Check 4). Sin EXCLUDE_FILES: esa
# lista es para el contenido autorreferente (tests/, pentesting/…) y no debe dejar pasar un .pem o un
# id_rsa por estar en esas carpetas. Ningún fichero versionado coincide hoy con el patrón prohibido.
changed_files() {
  cd "$ROOT_DIR" || exit 2
  case "$MODE" in
    --staged) git diff --cached --diff-filter=ACMR --name-only ;;
    --pr)     git diff origin/main...HEAD --diff-filter=ACMR --name-only ;;
  esac
}

# check_forbidden_files — Check 4. Va aparte porque también corre cuando no hay líneas añadidas:
# un .p12/.pfx binario o un .env vacío no aportan ninguna línea `+` y antes salían como CLEAN.
check_forbidden_files() {
  if [ "$MODE" = "--full-repo" ]; then
    echo "-- Check 4: Forbidden files (skipped in full-repo mode)"; return 0
  fi
  echo "-- Check 4: Forbidden files"
  local changed forbid
  changed=$(changed_files 2>/dev/null || true)
  forbid=$(echo "$changed" | grep -iE "\.(env|pat|secret|pem|p12|pfx|key)$|id_rsa|id_ed25519" || true)
  if [ -n "$forbid" ]; then
    echo "::error::BLOCKED: Forbidden file types"
    echo "$forbid" | while read -r f; do echo "  FAIL $f"; done
    FAILS=$((FAILS + 1))
  else echo "  OK"; fi
}

# check_session_links — Check 9 (lección L17): un enlace de sesión de Claude en una línea AÑADIDA del diff
# bloquea, con fichero y línea. El estado de sesión nunca se versiona en el repo público. Va aparte de
# get_lines: no aplica EXCLUDE_PATHS (ningún fichero legítimo, tampoco tests/, lleva un enlace de sesión;
# el patrón del escáner no se casa a sí mismo) y necesita el número de línea de la cabecera @@.
# Fuera de alcance: mensajes de commit, cuerpos de PR y --full-repo.
check_session_links() {
  [ "$MODE" = "--full-repo" ] && return 0
  echo "-- Check 9: Enlaces de sesión"
  local diff hits
  cd "$ROOT_DIR" || exit 2
  case "$MODE" in
    --staged) diff=$(git diff --text --cached --diff-filter=ACMR -U0 --no-color | tr -d '\000') ;;
    --pr)     diff=$(git diff --text origin/main...HEAD --diff-filter=ACMR -U0 --no-color | tr -d '\000') ;;
  esac
  hits=$(printf '%s\n' "$diff" | awk '
    /^diff --git /{hdr=1; f=""; next}
    hdr && /^\+\+\+ /{f=substr($0,5); sub(/\t$/,"",f); sub(/^b\//,"",f); next}
    /^@@ /{hdr=0; split($3,a,","); n=substr(a[1],2)+0; next}
    hdr{next}
    /^\+/{if ($0 ~ /claude\.ai\/code\/session_[A-Za-z0-9]/) print f ":" n; n++; next}
    /^ /{n++}')
  if [ -n "$hits" ]; then
    echo "::error::BLOCKED: Enlace de sesión de Claude en el diff (L17: el estado de sesión no se versiona)"
    echo "$hits" | while read -r h; do echo "  FAIL $h"; done
    FAILS=$((FAILS + 1))
  else echo "  OK"; fi
}

# git_source_ok — 0 si git puede calcular la fuente del modo actual (diff o lista de ficheros).
git_source_ok() {
  local rc=0
  case "$MODE" in
    --staged) git -C "$ROOT_DIR" diff --cached --quiet >/dev/null 2>&1 || rc=$? ;;
    --pr)     git -C "$ROOT_DIR" diff --quiet origin/main...HEAD >/dev/null 2>&1 || rc=$? ;;
    --full-repo) git -C "$ROOT_DIR" ls-files >/dev/null 2>&1 || rc=2 ;;
  esac
  [ "$rc" -le 1 ]
}

if ! git_source_ok; then
  echo "ERROR: git no pudo calcular el contenido a escanear (mode: $MODE). No se ha escaneado nada." >&2
  add_gap "git-diff:unreadable"
  finish
fi
ADDED_LINES=$(get_lines 2>/dev/null || true)
if [ -z "$ADDED_LINES" ]; then
  echo "No content lines to scan."
  check_forbidden_files
  check_session_links
  [ "$FAILS" -gt 0 ] && echo "BLOCKED — $FAILS violation(s)"
  finish
fi
LINE_COUNT=$(echo "$ADDED_LINES" | wc -l)
echo "Scanning $LINE_COUNT lines (mode: $MODE)"

# ── Check 1: Blocklist (dynamic or fallback to static) ─────────────────────
echo "-- Check 1: Blocklist"
if [ -z "$DYN_BLOCKLIST" ]; then
  GEN="$SCRIPT_DIR/generate-blocklist.sh"
  if [ -f "$GEN" ]; then
    DYN_BLOCKLIST=$(mktemp)
    bash "$GEN" > "$DYN_BLOCKLIST" 2>/dev/null || add_gap "blocklist:unreadable"
    trap "rm -f '$DYN_BLOCKLIST'" EXIT
    echo "  (auto-generated $(wc -l < "$DYN_BLOCKLIST") patterns from workspace)"
  else
    add_gap "blocklist:missing_tool"
  fi
elif [ ! -f "$DYN_BLOCKLIST" ] || [ ! -r "$DYN_BLOCKLIST" ]; then
  echo "  ERROR: --blocklist no existe o no se puede leer: $DYN_BLOCKLIST" >&2
  add_gap "blocklist:unreadable"
fi
ALL_PATTERNS=""
if [ -n "$DYN_BLOCKLIST" ] && [ -f "$DYN_BLOCKLIST" ]; then
  ALL_PATTERNS=$(grep -v "^#" "$DYN_BLOCKLIST" | grep -v "^$" | tr '\n' '|' | sed 's/|$//')
fi
if [ -n "$ALL_PATTERNS" ]; then
  # grep -E sale con 2 si un patrón es un regex inválido: es un gap, no un «OK».
  MATCHES=$(echo "$ADDED_LINES" | grep -iE "$ALL_PATTERNS"); grc=$?
  if [ "$grc" -ge 2 ]; then
    echo "  ERROR: la blocklist contiene un regex inválido (grep salió con $grc)" >&2
    add_gap "blocklist:unreadable"
  elif [ -n "$MATCHES" ]; then
    MATCH_COUNT=$(echo "$MATCHES" | wc -l)
    echo "::error::BLOCKED: Blocklist terms found ($MATCH_COUNT lines)"
    echo "$MATCHES" | head -15 | while read -r l; do echo "  FAIL $l"; done
    [ "$MATCH_COUNT" -gt 15 ] && echo "  ... and $((MATCH_COUNT - 15)) more"
    FAILS=$((FAILS + 1))
  else echo "  OK"; fi
else echo "  WARN: No blocklist patterns (generate-blocklist.sh missing?)"; add_gap "blocklist:not_executed"; fi

# ── Check 2: Credentials ──────────────────────────────────────────────────
echo "-- Check 2: Credentials"
CRED=$(echo "$ADDED_LINES" | grep -iE \
  "(AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{36}|github_pat_|AIza[0-9A-Za-z_-]{35}|-----BEGIN.*(PRIVATE|RSA).*KEY)" \
  | grep -v "regex\|pattern\|detect\|example\|pentest\|grep\|SECRETS_PATTERN" \
  | grep -v "VALIDATE\|validate\|PRIVATE_KEY:" \
  | grep -v "BEGIN.*KEY-----$\|'.*KEY.*'\|\".*KEY.*\"" \
  | grep -v "\\\\|sed\\|awk\\|echo.*test\\|-E '" \
  | grep -vE "rx:[[:space:]]*/|kind:[[:space:]]*\"(github-pat|openai-key|anthropic-key|azure-sas)|\`(ghp_|github_pat_|AIza|AKIA)|GITHUB_PAT_FILE=|\"kind\":\"github-pat" \
  | grep -vE "(SEC-[0-9]+|Credencial|token_type|prefix =|ya-detectados|conn strings|tokens,|token real|tokens real)" \
  | grep -vE "CHANGELOG\.d/|hook-multihandler-baseline|savia-shield-opencode|security-guardian\.md" || true)
if [ -n "$CRED" ]; then
  echo "::error::BLOCKED: Credentials detected"
  echo "$CRED" | head -5 | while read -r l; do echo "  FAIL $l"; done
  FAILS=$((FAILS + 1))
else echo "  OK"; fi

# ── Check 3: Real emails ──────────────────────────────────────────────────
echo "-- Check 3: Emails"
EMAILS=$(echo "$ADDED_LINES" | grep -oiE "[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}" \
  | grep -v "@example\.\|@test\.\|@contoso\.\|@miorganizacion\.\|@anthropic\.\|@github\.\|@savia\.dev\|@empresa\.\|@cliente\." \
  | grep -v "@domain\.\|@org\.\|@co\.\|@company\.\|@cliente-alpha\.\|@cliente-beta\.\|@acme\." \
  | grep -v "\.example$\|\.invalid$\|\.test$" \
  | grep -vE "^@[a-z]+\.[a-z]+$" \
  | grep -vE "@kotlinx\.|@orders\.|@router\.|@app\.|@pytest\.|@override|@mcp\.|@server\." \
  | grep -vE "^i@izs\.me$" `# SE-425: aviso público de npm (deprecated de glob) en package-lock.json` \
  | grep -viE "@[0-9]+(\.[0-9]+)+(\.min)?\.(js|mjs|cjs|css)(\.map)?$" `# PR #1676: versión + extensión de código al final (lib@1.0.0.js, react@18.2.0.min.js) no es email; a@1.2.example.org y x@163.com siguen detectándose` \
  | sort -u || true)
if [ -n "$EMAILS" ]; then
  echo "::error::BLOCKED: Real emails found"
  echo "$EMAILS" | while read -r e; do echo "  FAIL $e"; done
  FAILS=$((FAILS + 1))
else echo "  OK"; fi

# ── Check 4: Forbidden files (skip for full-repo — files already committed) ─
check_forbidden_files

# ── Check 5: Merge conflict markers ───────────────────────────────────────
echo "-- Check 5: Conflict markers"
if echo "$ADDED_LINES" | grep -qE "^\+<{7}|^\+>{7}|^\+={7}"; then
  echo "::error::BLOCKED: Merge conflict markers"; FAILS=$((FAILS + 1))
else echo "  OK"; fi

# ── Check 6: Proper noun heuristic ────────────────────────────────────────
echo "-- Check 6: Proper nouns"
NOUNS=$(echo "$ADDED_LINES" | grep -v "^+#\|^+//\|^+\*\|import \|class " \
  | grep -oE "\b[A-Z][a-z]+\s+[A-Z][a-z]+(\s+[A-Z][a-z]+)?" | sort -u || true)
if [ -n "$NOUNS" ]; then
  ALLOW=""; [ -f "$ALLOWLIST" ] && ALLOW=$(grep -v "^#" "$ALLOWLIST" | grep -v "^$" | tr '\n' '|' | sed 's/|$//')
  FLAGGED="$NOUNS"; [ -n "$ALLOW" ] && FLAGGED=$(echo "$NOUNS" | grep -vE "$ALLOW" || true)
  if [ -n "$FLAGGED" ]; then
    NOUN_COUNT=$(echo "$FLAGGED" | wc -l)
    echo "  WARN: $NOUN_COUNT proper nouns not in allowlist (top 10):"
    echo "$FLAGGED" | head -10 | while read -r n; do echo "    ? $n"; done
    WARNS=$((WARNS + 1))
  else echo "  OK"; fi
else echo "  OK"; fi

# ── Check 7: Private IPs ──────────────────────────────────────────────────
echo "-- Check 7: Private IPs"
IPS=$(echo "$ADDED_LINES" | grep -oE "(192\.168\.[0-9]+\.[0-9]+|10\.[0-9]+\.[0-9]+\.[0-9]+)" | sort -u || true)
if [ -n "$IPS" ]; then
  echo "  WARN: Private IPs:"; echo "$IPS" | while read -r i; do echo "    ? $i"; done
  WARNS=$((WARNS + 1))
else echo "  OK"; fi

# ── Check 8: Real project paths ───────────────────────────────────────────
echo "-- Check 8: Project paths"
GENERIC="proyecto-alpha|proyecto-beta|sala-reservas|example|test|demo|sample|template"
PROJS=$(echo "$ADDED_LINES" | grep -oiE "projects/[a-z][a-z0-9_-]+" \
  | grep -v "projects/\*\|projects/{" | grep -viE "$GENERIC" | sort -u || true)
if [ -n "$PROJS" ]; then
  echo "  WARN: Non-generic project paths:"
  echo "$PROJS" | head -10 | while read -r p; do echo "    ? $p"; done
  WARNS=$((WARNS + 1))
else echo "  OK"; fi

# ── Check 9: Enlaces de sesión de Claude (L17) ────────────────────────────
check_session_links

# ── Check 10: Home path con el usuario real ─────────────────────────────────
# /home/<usuario-real>/… publica el nombre de usuario de la operadora (repo público). El usuario sale
# del entorno (SAVIA_HOME_USER o `id -un`), nunca del repo. Los genéricos no activan el check (este
# escaneo del diff, en CI con usuario runner, no actúa). Lista única: tests/structure/test-script-safety.bats
# la lee de aquí y la usa en CI con su propio criterio (cualquier /home/<nombre> no genérico en scripts/).
HOME_GENERIC_USERS="root|runner|user|users|ubuntu|vagrant|node|you|u|me|x|usuario|savia|home|nobody"
echo "-- Check 10: Home path"
HOME_USER="${SAVIA_HOME_USER:-$(id -un 2>/dev/null || true)}"
if [ -n "$HOME_USER" ] && printf '%s\n' "$HOME_USER" | grep -Eqx "$HOME_GENERIC_USERS"; then HOME_USER=""; fi
if [ -n "$HOME_USER" ]; then
  HOME_RE="/home/$(printf '%s' "$HOME_USER" | sed 's/[][\.*^$+?(){}|/]/\\&/g')([^A-Za-z0-9_.-]|\$)"
  HOMES=$(echo "$ADDED_LINES" | grep -E "$HOME_RE" || true)
  if [ -n "$HOMES" ]; then
    echo "::error::BLOCKED: Home path con el usuario real (usa ~, \$HOME o <repo>)"
    echo "$HOMES" | head -10 | while read -r l; do echo "  FAIL $l"; done
    FAILS=$((FAILS + 1))
  else echo "  OK"; fi
else echo "  OK (usuario genérico, nada que buscar)"; fi

# ── Results ────────────────────────────────────────────────────────────────
echo ""; echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
if [ $FAILS -gt 0 ]; then echo "BLOCKED — $FAILS violation(s), $WARNS warning(s)"
elif [ ${#GAPS[@]} -gt 0 ]; then echo "UNKNOWN — escaneo incompleto, $WARNS warning(s)"
elif [ $WARNS -gt 0 ]; then echo "PASSED with $WARNS warning(s)"
else echo "CLEAN — no violations"; fi
finish
