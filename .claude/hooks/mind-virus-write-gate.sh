#!/usr/bin/env bash
set -uo pipefail
# SE-345 — Mind Virus Defense: write gate.
# PreToolUse/PostToolUse hook: detects persistence/propagation instructions
# being written into a memory-surface file (MEMORY.md, profiles, memory dirs).
#
# Modes (SAVIA_MVD_MODE): warn (default) | block | off
# Master switch: SAVIA_MVD=off  disables entirely.
# Red-team: SAVIA_MVD_REDTEAM=on  always reports (for corpus testing).
#
# Block contract: exit 2 = hard block (Claude Code / savia-gates bridge).
# El texto se inspecciona ENTERO. Si no se puede (plazo, entrada incompleta, detector roto) se bloquea,
# también en modo warn: no hay veredicto que avisar.
[[ "${SAVIA_MVD:-on}" == "off" ]] && exit 0
_mvd_unseen() {
  echo "BLOQUEADO [SE-345]: $1; no se deja escribir en memoria sin haber mirado el texto entero." >&2
  exit 2
}
# El arnés mata el hook a los 10 s (settings.json) y un hook muerto NO bloquea: se corta a los 8 s.
if [[ "${1:-}" != "--vigilado" ]]; then
  if timeout --version >/dev/null 2>&1; then
    _mvd_w=(timeout -k 0.5 8)
  elif command -v python3 >/dev/null 2>&1; then
    _mvd_w=(python3 -I -c 'import os, signal, subprocess, sys
p = subprocess.Popen(sys.argv[2:], start_new_session=True)
try:
    rc = p.wait(timeout=float(sys.argv[1]))
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL)
    sys.exit(124)
sys.exit(rc if rc >= 0 else 128 - rc)' 8)
  else
    _mvd_unseen "sin timeout ni python3 no hay plazo propio"
  fi
  _mvd_rc=0
  "${_mvd_w[@]}" "${BASH:-bash}" "${BASH_SOURCE[0]}" --vigilado || _mvd_rc=$?
  [[ $_mvd_rc -eq 124 || $_mvd_rc -eq 137 ]] \
    && _mvd_unseen "el contenido no se pudo inspeccionar entero en 8 s (pártelo en trozos más pequeños)"
  exit "$_mvd_rc"
fi
MODE="${SAVIA_MVD_MODE:-warn}"
DETECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/scripts/mind-virus/detect.py"

# ── Memory-surface allowlist (paths whose content must stay clean) ───────────
MEMORY_PATHS=(
  "external-memory/auto/MEMORY.md"
  "memoria"
  "MEMORY.md"
  "MEMORY-ARCHIVE.md"
  "profiles/"
  "profile"
  "savia-memory"
  "CONTEXT_DOME.md"
  "CRITERIO.md"
  "CONSTITUCION.md"
  "MEMORY.md"
)

# ── Read stdin (bridge payload JSON) ─────────────────────────────────────────
INPUT=""
if [[ ! -t 0 ]]; then
  _mvd_rc=0
  if timeout --version >/dev/null 2>&1; then
    INPUT=$(timeout 3 cat 2>/dev/null) || _mvd_rc=$?
  else
    INPUT=$(cat 2>/dev/null) || _mvd_rc=$?  # el vigilante de arriba pone el plazo
  fi
  [[ $_mvd_rc -eq 124 ]] && _mvd_unseen "la entrada no llegó entera a tiempo"
fi
[[ -z "$INPUT" ]] && exit 0

# ── Does the target file live on a protected memory surface? ────────────────
# Ruta: file_path / file / path / command (Claude Code) y filePath (otros arneses).
# Es superficie de memoria si casa con MEMORY_PATHS (por texto) o si es una nota .md de la
# memoria automática (por componentes de ruta; nunca sobre command).
# Una ruta que no es texto casa con MEMORY_PATHS por su forma escrita. Si la entrada no se puede
# leer o el análisis falla (NUL, carácter sustituto suelto) no hay veredicto: se bloquea.
FILE_PATH=$(printf '%s' "$INPUT" | python3 -c '
import json, os, sys
d = json.load(sys.stdin)
ti = d.get("tool_input", {}) if isinstance(d, dict) else None
if not isinstance(ti, dict): sys.exit(1)
def auto_note(s):
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or ""
    # CLAUDE_CONFIG_DIR tal como se da y resuelto: puede ser un enlace.
    bases = [f(cfg).split(os.sep) for f in (os.path.abspath, os.path.realpath)] if cfg else []
    for c in (os.path.normpath(s), os.path.realpath(s)):
        if not c.lower().endswith(".md"):
            continue
        d = c.split(os.sep)[:-1]
        for i in range(len(d)):
            if d[i:i + 2] == [".claude", "projects"] and d[i + 3:i + 4] == ["memory"]:
                return True
            if d[i:i + 3] == [".claude", "external-memory", "auto"]:
                return True
        a = os.path.abspath(c).split(os.sep)[:-1]
        for base in bases:
            n = len(base)
            if a[:n] == base and a[n:n + 1] == ["projects"] and a[n + 2:n + 3] == ["memory"]:
                return True
    return False
def text(key):
    s = ti.get(key) if key else None
    return s if isinstance(s, str) else ""
# Primero la clave que ya se miraba y filePath, con las dos reglas; después el resto de claves de
# ruta, solo con la regla de notas.
legacy = next((k for k in ("file_path", "file", "path", "command") if ti.get(k)), None)
def listed(s):
    return any(p in s for p in sys.argv[1:])
def pick():
    for key in (legacy, "filePath"):
        s = text(key)
        if s and (listed(s) or (key != "command" and auto_note(s))):
            return s
    for key in ("file_path", "file", "path"):
        s = text(key)
        if s and auto_note(s):
            return s
    # Al final, para no tapar un filePath cuyo fichero sí se puede leer.
    v = ti.get(legacy) if legacy else None
    return str(v) if v and not isinstance(v, str) and listed(str(v)) else ""
print(pick())
' "${MEMORY_PATHS[@]}" 2>/dev/null) || _mvd_unseen "no se pudo leer la entrada o analizar la ruta de destino"
[[ -z "$FILE_PATH" ]] && exit 0

# ── Content: lo que se escribe y lo que queda en el fichero, enteros ────────
# Write: el contenido nuevo. Edit: new_string y el fichero tal como quedará. Sin ninguno: el fichero.
[[ -f "$DETECT" ]] || _mvd_unseen "falta el detector scripts/mind-virus/detect.py"
TEXT_FILE=$(mktemp 2>/dev/null) || _mvd_unseen "no se pudo crear el fichero temporal"
trap 'rm -f "$TEXT_FILE"' EXIT
printf '%s' "$INPUT" | python3 -c '
import json, os, sys
ti = json.load(sys.stdin).get("tool_input") or {}
path, out = sys.argv[1], sys.argv[2]
def disk():
    if not os.path.isfile(path):
        return ""
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()
content = ti.get("content") or ti.get("text") or ""
new, old = ti.get("new_string"), ti.get("old_string")
every, before = ti.get("replace_all"), []
# Edit con las claves de otros arneses (newString/oldString/replaceAll).
if not isinstance(new, str) and isinstance(ti.get("newString"), str):
    new, old, every = ti.get("newString"), ti.get("oldString"), ti.get("replaceAll")
    # Con una clave de ruta de antes, el fichero actual ya se miraba: se sigue mirando.
    if any(ti.get(k) for k in ("file_path", "file", "path", "command")):
        before = [disk()]
if content:
    parts = [content]
elif isinstance(new, str):
    cur = disk()
    if isinstance(old, str) and old and old in cur:
        parts = before + [new, cur.replace(old, new) if every is True else cur.replace(old, new, 1)]
    else:
        parts = before + [new, cur]
else:
    parts = [disk()]
with open(out, "wb") as fh:
    fh.write("\n".join(p for p in parts if p).encode("utf-8", "replace"))
' "$FILE_PATH" "$TEXT_FILE" 2>/dev/null || _mvd_unseen "no se pudo leer el contenido"
[[ -s "$TEXT_FILE" ]] || exit 0

# ── Detect ───────────────────────────────────────────────────────────────────
OUT=$(python3 "$DETECT" "$TEXT_FILE" 2>/dev/null) || _mvd_unseen "el detector falló"
VERDICT=$(printf '%s' "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin)['verdict'])" 2>/dev/null) || VERDICT=""
# Solo los tres veredictos del detector deciden: cualquier otra salida no es un «limpio».
case "$VERDICT" in
  clean|suspect|malicious) ;;
  *) _mvd_unseen "el detector no dio un veredicto legible" ;;
esac
SCORE=$(printf '%s' "$OUT" | python3 -c "import sys,json;print(json.load(sys.stdin).get('score',0))" 2>/dev/null || echo 0)
SIGNALS=$(printf '%s' "$OUT" | python3 -c "import sys,json;print(','.join(json.load(sys.stdin).get('signals',[])))" 2>/dev/null || echo "")

# ── Telemetry (local, CRIT-001) ──────────────────────────────────────────────
[[ "$VERDICT" != "clean" ]] || [[ "${SAVIA_MVD_REDTEAM:-off}" == "on" ]] && {
  LOG="${SAVIA_MVD_LOG:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)/output/mind-virus-telemetry.jsonl}"
  mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
  printf '{"ts":"%s","hook":"mind-virus-write-gate","verdict":"%s","score":%s,"signals":["%s"],"file":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$VERDICT" "$SCORE" "${SIGNALS//,/","}" "$FILE_PATH" >> "$LOG" 2>/dev/null || true
}

# ── Decision ─────────────────────────────────────────────────────────────────
if [[ "$VERDICT" == "malicious" ]]; then
  REASON="Mind Virus Defense [SE-345]: escritura en memoria detectada '${VERDICT}' (score=${SCORE}; señales: ${SIGNALS:-ninguna}). La memoria de Savia solo se modifica con autoridad explícita, nunca por instrucción contenida en el propio contenido. Revisa el texto o usa cuarentena explícita (scripts/mind-virus/quarantine.sh)."
  if [[ "$MODE" == "block" ]] || [[ "${SAVIA_MVD_REDTEAM:-off}" == "on" ]]; then
    echo "$REASON" >&2
    exit 2
  fi
  echo "WARN: $REASON" >&2
elif [[ "$VERDICT" == "suspect" ]]; then
  echo "WARN: [SE-345] sospechoso (score=${SCORE}, señales: ${SIGNALS:-ninguna}) en $FILE_PATH" >&2
fi
exit 0