#!/usr/bin/env bash
# corporate-no-write-assert.sh — SE-271 S5: Assert no corp input → instance write
set -uo pipefail
#
# Usage:
#   scripts/corporate-no-write-assert.sh [--corp-registry PATH]
#
# Scans for remote input patterns that could modify instance config.
# Exit 0=clean, 1=found write path.
#
# Alcance real (revisión r1, P2): remote-exec: solo detecta curl|wget encadenado a sh/bash en
# líneas que contienen «registry» o «corporate»; una descarga desde otro host (p. ej.
# corp.example.com) no se ve. Ampliarlo a cualquier URL daba falsos positivos masivos.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# Fail-closed: un error al escanear nunca puede dar «clean» (auditoría 2026-12-11, P2-7).
fail_scan() {
  echo "ASSERTION ERROR: $1" >&2
  printf '{"assertion":"no-write-path","status":"error","paths":[]}\n'
  exit 2
}

cd "$REPO_ROOT" 2>/dev/null || fail_scan "REPO_ROOT no accesible: $REPO_ROOT"

FOUND=()
EXIT_CODE=0

SCAN_DIRS="scripts .opencode/hooks .opencode/plugins docs"

for d in $SCAN_DIRS; do
  [[ -d "$d" ]] || fail_scan "directorio de escaneo ausente: $d"
done

# Enumeración sin eval. Antes, «eval find … \( … \)» fallaba con error de sintaxis (stderr a
# /dev/null) y el escáner no leía ningún fichero: «clean» por ceguera. Ahora se recorre de verdad
# y cualquier fallo de find o de grep aborta (fail-closed).
FILE_LIST="$(mktemp)" || fail_scan "no se pudo crear la lista temporal"
trap 'rm -f "$FILE_LIST" "$FILE_LIST.err"' EXIT
find $SCAN_DIRS -type f \( -name '*.sh' -o -name '*.ts' -o -name '*.py' -o -name '*.md' \) -print0 \
  > "$FILE_LIST" 2> "$FILE_LIST.err" || fail_scan "find falló: $(head -n 1 "$FILE_LIST.err")"
[[ -s "$FILE_LIST.err" ]] && fail_scan "find con errores: $(head -n 1 "$FILE_LIST.err")"

check_pattern() {
  local desc="$1" pat="$2" hits f
  # Un grep por patrón sobre toda la lista (no uno por fichero: 3000 ficheros × 9 patrones).
  # Cualquier salida por stderr (fichero ilegible, regex inválida) aborta; no-coincidencia no escribe nada.
  hits=$(xargs -0 grep -l -e "$pat" < "$FILE_LIST" 2> "$FILE_LIST.err")
  [[ -s "$FILE_LIST.err" ]] && fail_scan "grep falló: $(head -n 1 "$FILE_LIST.err")"
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    [[ "$f" == *"no-write-assert"* ]] && continue
    [[ "$f" == *"corporate-attest"* ]] && continue
    FOUND+=("$f:$desc")
    EXIT_CODE=1
  done <<< "$hits"
}

# Los patrones nombran el origen remoto («registry»): con «regist» casaban «registra/registro» y,
# una vez que el escáner lee de verdad, daban miles de falsos positivos.
# Pattern: fetch remote content and write to instance config
check_pattern "fetch+write-config" 'curl.*>.*settings\|wget.*-O.*config\|fetch.*>.*\.claude'
# Pattern: read remote then pipe to instance path
check_pattern "remote-pipe-instance" 'cat.*registry.*>.*config\|cat.*registry.*>.*settings'
# Pattern: remote execution (curl|bash pattern) desde el registro corporativo
check_pattern "remote-exec" '^[[:space:]]*\(curl\|wget\)[^|]*\(registry\|corporate\)[^|]*|[[:space:]]*\(ba\)\?sh\([[:space:]]\|$\)'
# Pattern: copy remote to local hooks/plugins
check_pattern "copy-remote-hooks" 'cp.*registry.*hooks\|cp.*registry.*plugins'
# Pattern: sync remote to local
check_pattern "sync-remote" 'rsync.*registry\|scp.*registry'
# Pattern: source remote into shell
check_pattern "source-remote" '^[[:space:]]*\(source\|\.\)[[:space:]]\+[^[:space:]]*registry'
# Pattern: git pull from remote registry
check_pattern "git-pull-registry" '^[[:space:]]*git[[:space:]].*\(pull\|fetch\).*registry'
# Pattern: Python remote read then write
check_pattern "py-remote-write" '\(urlopen\|requests\.\|http\).*registry.*\(json\.dump\|\.write\|open(.*w\)'
# Pattern: TS remote import then apply
check_pattern "ts-remote-import" 'registry.*import.*apply\|registry.*require.*apply'

if [[ $EXIT_CODE -eq 0 ]]; then
  echo '{"assertion":"no-write-path","status":"clean","paths":[]}'
else
  echo "ASSERTION FAILED: write path detected" >&2
  for fp in "${FOUND[@]}"; do
    echo "  $fp" >&2
  done
  printf '{"assertion":"no-write-path","status":"violated","paths":['
  sep=""
  for fp in "${FOUND[@]}"; do
    printf '%s"%s"' "$sep" "$fp"
    sep=", "
  done
  printf ']}\n'
fi

exit $EXIT_CODE
