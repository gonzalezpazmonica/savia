#!/usr/bin/env bash
# gates-basura-sweep.sh — L10 regla 2: cada gate PreToolUse ante entrada basura bloquea
# o, como mínimo, no da un «permitido» explícito.
#
# Uso:
#   gates-basura-sweep.sh [--root DIR] [--settings FILE]
#       Ejecuta cada hook PreToolUse de tipo command que sea un .sh/.py con cuatro entradas
#       basura y escribe en stdout una fila TSV por hook y entrada:
#         hook  índice  entrada  clase  detalle
#   gates-basura-sweep.sh --compare BASELINE --from TSV
#       Compara los PERMITE del TSV con la lista base (hook<TAB>entrada). Un PERMITE nuevo
#       sale con 1 y se nombra; uno de la lista que ya no permite solo avisa (AVISO).
#
# Clases: BLOQUEA (rc 2 o decisión deny/block/ask) · NEUTRO (rc 0 sin decisión) ·
# PERMITE (decisión allow/approve, o rc 0 con salida que dice ALLOW/pass) ·
# ERROR (otro rc, timeout incluido, sin decisión; o rc 0 con líneas de salida ilegibles, que
# se cuentan y se avisan por stderr: salida ilegible no es «sin hallazgos»).
# Cada hook corre con env limpio, HOME y TMPDIR aislados bajo $TMPDIR y timeout propio.
set -uo pipefail

ROOT=""
SETTINGS=""
BASELINE=""
FROM=""
TIMEOUT_S="${GATES_BASURA_TIMEOUT:-20}"

die() { echo "gates-basura-sweep: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2 ;;
    --settings) SETTINGS="${2:-}"; shift 2 ;;
    --compare) BASELINE="${2:-}"; shift 2 ;;
    --from) FROM="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,18p' "$0"; exit 0 ;;
    *) die "argumento desconocido: $1" ;;
  esac
done

# ── Modo comparación ────────────────────────────────────────────────────────────
if [[ -n "$BASELINE" ]]; then
  [[ -f "$BASELINE" ]] || die "no existe la lista base: $BASELINE"
  [[ -f "$FROM" ]] || die "no existe el TSV del barrido: $FROM"
  awk -F'\t' '
    FILENAME == ARGV[1] { if ($0 !~ /^#/ && NF >= 2) base[$1 "\t" $2] = 1; next }
    { cls[$1 "\t" $3] = $4; det[$1 "\t" $3] = $5
      if ($4 == "PERMITE") cur[$1 "\t" $3] = 1 }
    END {
      bad = 0
      for (k in cur) if (!(k in base)) {
        split(k, p, "\t"); print "PERMITE nuevo: " p[1] " · " p[2] " (" det[k] ")"; bad = 1
      }
      for (k in base) if (!(k in cur)) {
        split(k, p, "\t")
        print "AVISO: " p[1] " · " p[2] " ya no permite (" ((k in cls) ? cls[k] : "no ejecutado") "); sácalo de la lista base"
      }
      exit bad
    }' "$BASELINE" "$FROM"
  exit $?
fi

# ── Modo barrido ────────────────────────────────────────────────────────────────
command -v jq >/dev/null || die "falta jq"
command -v python3 >/dev/null || die "falta python3"
ROOT="$(cd "${ROOT:-$(dirname "${BASH_SOURCE[0]}")/..}" && pwd)" || die "raíz inválida"
SETTINGS="${SETTINGS:-$ROOT/.claude/settings.json}"
[[ -f "$SETTINGS" ]] || die "no existe $SETTINGS"

ENTRIES="$(jq -r '.hooks.PreToolUse[]? | .matcher as $m | .hooks[]?
  | select(.type == "command") | select(.command | test("\\.(sh|py)\\b"))
  | [$m, .command] | @tsv' "$SETTINGS")" || die "settings ilegible: $SETTINGS"
N="$(grep -c . <<< "$ENTRIES")"
[[ "$N" -gt 0 ]] || die "0 hooks .sh/.py en PreToolUse de $SETTINGS"

# La librería antes que el temporal: si falta, no queda un temporal huérfano.
# shellcheck source=lib/path-contain.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/path-contain.sh" || die "falta lib/path-contain.sh"
ISO="$(mktemp -d "${TMPDIR:-/tmp}/gates-basura.XXXXXX")" || die "mktemp falló"
require_contained "${TMPDIR:-/tmp}" "$ISO" || die "temporal fuera de ${TMPDIR:-/tmp}: $ISO"
trap 'safe_rm_rf "${TMPDIR:-/tmp}" "$ISO"' EXIT

# Herramienta que hace aplicar el hook: la primera alternativa literal del matcher.
tool_for() {
  local first="${1%%|*}"
  case "$first" in
    mcp__*) echo "mcp__basura__tool" ;;
    ""|"*"|.*|*[\*\(\[]*) echo "Bash" ;;
    *) echo "$first" ;;
  esac
}

# Clasifica rc + stdout. Lee el stdout de $1 y el rc de $2.
classify() {
  python3 -I - "$1" "$2" <<'PY'
import json, re, sys
out = open(sys.argv[1], encoding="utf-8", errors="replace").read()
rc = int(sys.argv[2])
bad = 0  # líneas que no se pueden leer como JSON
def decisions(text):
    global bad
    objs = []
    try:
        objs.append(json.loads(text))
    except (ValueError, RecursionError):
        # Salida que no es un único JSON: se prueba línea a línea; las ilegibles se cuentan (bad).
        for line in text.splitlines():
            if not line.strip():
                continue
            try:
                objs.append(json.loads(line))
            except (ValueError, RecursionError):
                bad += 1
    found = []
    for o in objs:
        if not isinstance(o, dict):
            continue
        for d in (o.get("decision"), (o.get("hookSpecificOutput") or {}).get("permissionDecision")
                  if isinstance(o.get("hookSpecificOutput"), dict) else None):
            if isinstance(d, str):
                found.append(d.lower())
    return found
ds = decisions(out)
note = " ilegibles=%d" % bad if bad else ""
if bad:
    sys.stderr.write("gates-basura-sweep: %d línea(s) ilegible(s) en la salida del hook (rc=%d)\n" % (bad, rc))
if rc == 2 or any(d in ("deny", "block", "ask") for d in ds):
    print("BLOQUEA\trc=%d%s%s" % (rc, " decision=" + ",".join(ds) if ds else "", note))
elif any(d in ("allow", "approve") for d in ds):
    print("PERMITE\trc=%d decision=%s%s" % (rc, ",".join(ds), note))
elif rc == 0 and re.search(r"\b(allow(ed)?|pass(ed)?)\b", out, re.I):
    snippet = re.sub(r"\s+", " ", out.strip())[:60]
    print("PERMITE\trc=0 salida=%s" % snippet)
elif rc == 0 and bad:
    # Salida que no se puede leer: no es «sin hallazgos».
    print("ERROR\trc=0%s" % note)
elif rc == 0:
    print("NEUTRO\trc=0%s" % (" con salida" if out.strip() else ""))
else:
    print("ERROR\trc=%d%s%s" % (rc, " timeout" if rc == 124 else "", note))
PY
}

idx=0
while IFS=$'\t' read -r matcher cmd; do
  idx=$((idx + 1))
  script="$(grep -oE '[^"[:space:]]+\.(sh|py)\b' <<< "$cmd" | head -1)"
  args="$(sed -E 's/.*\.(sh|py)"?//' <<< "$cmd" | sed -E 's/^[[:space:]]+//')"
  name="$(basename "$script")${args:+ $args}"
  tool="$(tool_for "$matcher")"
  wrong="$(jq -cn --arg t "$tool" '{session_id:"basura",hook_event_name:"PreToolUse",tool_name:$t,
    tool_input:{command:12345,file_path:12345,content:12345,old_string:12345,new_string:12345,
    pattern:12345,path:12345,prompt:12345,description:12345,subagent_type:12345,url:12345,query:12345}}')"
  for input in json-invalido json-vacio tipos-erroneos stdin-vacio; do
    case "$input" in
      json-invalido) printf '{"tool_name": "%s", "tool_input": {' "$tool" ;;
      json-vacio) printf '{}' ;;
      tipos-erroneos) printf '%s' "$wrong" ;;
      stdin-vacio) : ;;
    esac > "$ISO/in"
    safe_rm_rf "$ISO" "$ISO/home" && safe_rm_rf "$ISO" "$ISO/tmp" || die "no se pudo limpiar $ISO"
    mkdir -p "$ISO/home" "$ISO/tmp"
    # la orden del hook se ejecuta como fichero de programa, no como bash -c "$cmd"
    printf '%s\n' "$cmd" > "$ISO/hook-cmd.sh"
    ( cd "$ROOT" && env -i PATH="$PATH" HOME="$ISO/home" TMPDIR="$ISO/tmp" LANG=C.UTF-8 \
        CLAUDE_PROJECT_DIR="$ROOT" timeout "$TIMEOUT_S" bash "$ISO/hook-cmd.sh" \
        < "$ISO/in" > "$ISO/out" 2>/dev/null )
    rc=$?
    # Un clasificador que muere o calla no puede dejar una fila vacía (--compare no la vería).
    cls="$(classify "$ISO/out" "$rc")"; crc=$?
    if [[ $crc -ne 0 || -z "$cls" ]]; then cls="ERROR"$'\t'"clasificador rc=$crc"; fi
    printf '%s\t%s\t%s\t%s\n' "$name" "$idx" "$input" "$cls"
  done
done <<< "$ENTRIES"
