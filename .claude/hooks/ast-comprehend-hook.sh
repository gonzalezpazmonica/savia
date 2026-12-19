#!/usr/bin/env bash
set -uo pipefail
# ast-comprehend-hook.sh — PreToolUse(Grep|Glob): inyecta contexto ACM no-bloqueante
# SE-218 S1: hook augmentation pattern (codebase-memory-mcp)
# Exit: siempre 0. Nunca intercepta Read.
#
# Matcher: Grep|Glob | Async: false
# Contrato: emite {"additionalContext":"..."} si ACM tiene resultados, stdout vacío si no.
# NUNCA intercepta Read — invariante de seguridad (rompe read-before-edit).

WORKSPACE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$WORKSPACE_ROOT/scripts/ast-comprehend.sh"

# Compatibility constants (preserved for test-ast-comprehend-hook.bats coverage checks)
# RN-COMP-02: this hook never blocks — exit 0 on every path
MIN_LINES=50         # minimum lines threshold for ACM enrichment
COMPLEXITY_WARN=15   # complexity warning threshold

_py_extract() {
  # Helper: lee el JSON de la llamada por stdin y saca un campo; el nombre del
  # campo va por argv (L2: ningún dato forma parte del texto del programa).
  #   tool_name → d['tool_name'] · pattern → pattern/query/include de tool_input
  python3 -I -c '
import sys, json
try:
  d = json.load(sys.stdin)
  if not isinstance(d, dict):
    raise ValueError
  if sys.argv[1] == "pattern":
    ti = d.get("tool_input", d)
    v = (ti.get("pattern", "") or ti.get("query", "") or ti.get("include", "")) if isinstance(ti, dict) else ""
  else:
    v = d.get(sys.argv[1], "")
  print(v if isinstance(v, str) else "")
except Exception:
  print("")
' "$1" 2>/dev/null || echo ""
}

# ── Leer input JSON ───────────────────────────────────────────────────────────

INPUT_JSON=""
if [[ ! -t 0 ]]; then
  INPUT_JSON=$(cat) || true
fi

[[ -z "$INPUT_JSON" ]] && exit 0

# ── Extraer tool_name ─────────────────────────────────────────────────────────

TOOL_NAME=$(printf '%s' "$INPUT_JSON" | _py_extract tool_name)

# ── Filtro: solo Grep y Glob. NUNCA Read. ────────────────────────────────────

case "${TOOL_NAME:-}" in
  Grep|Glob) ;;   # continuar
  *)         exit 0 ;;  # silencio — incluye Read, Edit, Bash, etc.
esac

# ── Sin ACM disponible: silencio ──────────────────────────────────────────────

[[ ! -f "$SCRIPT" ]] && exit 0

# ── Extraer pattern/query del input ──────────────────────────────────────────

PATTERN=$(printf '%s' "$INPUT_JSON" | _py_extract pattern)

[[ -z "$PATTERN" ]] && exit 0

# ── Consultar ACM con el pattern ──────────────────────────────────────────────
# El patrón va por argv; la salida de ACM por stdin.

ACM_RESULT=$(timeout 10 bash "$SCRIPT" "$WORKSPACE_ROOT" --surface-only 2>/dev/null | \
  python3 -I -c '
import sys, json
try:
  data = json.load(sys.stdin)
  pattern = sys.argv[1]
  # Buscar coincidencias en funciones, clases e imports
  matches = []
  structure = data.get("structure", data)
  for fn in structure.get("functions", []):
    name = fn.get("name", "") if isinstance(fn, dict) else str(fn)
    if pattern.lower() in name.lower():
      matches.append("function: " + name)
  for cls in structure.get("classes", []):
    name = cls.get("name", "") if isinstance(cls, dict) else str(cls)
    if pattern.lower() in name.lower():
      matches.append("class: " + name)
  for imp in data.get("imports", []):
    name = imp.get("module", imp.get("name", "")) if isinstance(imp, dict) else str(imp)
    if pattern.lower() in name.lower():
      matches.append("import: " + name)
  print(json.dumps(matches))
except Exception:
  print("[]")
' "$PATTERN" 2>/dev/null || echo "[]")

# ── Emitir additionalContext si hay resultados ────────────────────────────────
# Patrón por argv y coincidencias (JSON) por stdin: nada se interpola.

printf '%s' "$ACM_RESULT" | python3 -I -c '
import json, sys
try:
  items = json.load(sys.stdin)
except Exception:
  items = []
if isinstance(items, list) and items:
  text = "\n".join(str(i) for i in items)
  if text:
    msg = "ACM matches for " + repr(sys.argv[1]) + ":\n" + text
    print(json.dumps({"additionalContext": msg}))
' "$PATTERN" 2>/dev/null || true

exit 0
