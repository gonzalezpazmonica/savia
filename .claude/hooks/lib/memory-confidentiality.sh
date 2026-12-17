#!/bin/bash
# memory-confidentiality.sh — filtro fail-closed antes de persistir texto en memoria/propuestas.
# Reutiliza los detectores que ya existen en el repo, sin patrones propios:
#   secretos      scripts/guard_blocks.py (SECRET_RES, política secret-redaction-policy.md)
#   instrucciones scripts/injection-scan.py scan-stdin (misma fuente que prompt-injection-guard)
#   rutas HOME    scripts/path-redact.sh (modo stdin: reescribe $HOME)
# Uso: memory_text_is_safe "texto" → 0 si es seguro; 1 si hay hallazgo o no se puede evaluar.
# Fuente: auditoría Codex 2026-12-16 (memoria-captura / hooklib-memory-extract).

_MC_SCRIPTS="$(cd "${BASH_SOURCE[0]%/*}/../../../scripts" 2>/dev/null && pwd)"

memory_text_is_safe() {
  local text="$1"
  [[ -z "$text" ]] && return 0
  [[ -n "$_MC_SCRIPTS" ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  [[ -f "$_MC_SCRIPTS/guard_blocks.py" && -f "$_MC_SCRIPTS/injection-scan.py" \
     && -f "$_MC_SCRIPTS/path-redact.sh" ]] || return 1

  # 1) Secretos. El patrón genérico de «token largo» casa con rutas de URL legítimas
  #    (/a/b/c de 32+ caracteres): se aplica sin las URLs; el resto, sobre el texto completo.
  printf '%s' "$text" | python3 -I -c '
import re, sys
sys.path.insert(0, sys.argv[1])
import guard_blocks as g
t = sys.stdin.read()
generic = r"[A-Za-z0-9+/_=-]{32,}"
bare = re.sub(r"https?://[^\s\"<>)]+", " ", t)
for rx in g.SECRET_RES:
    probe = bare if rx.pattern == generic else t
    if rx.search(probe):
        sys.exit(1)
' "$_MC_SCRIPTS" 2>/dev/null || return 1

  # 2) Instrucciones inyectadas: solo ALLOW pasa (WARN, BLOCK y error de motor, no).
  local verdict
  verdict=$(printf '%s' "$text" | python3 -I "$_MC_SCRIPTS/injection-scan.py" scan-stdin 2>/dev/null) || return 1
  [[ "$verdict" == *'"decision": "ALLOW"'* ]] || return 1

  # 3) Rutas personales bajo $HOME.
  local redacted
  redacted=$(printf '%s' "$text" | bash "$_MC_SCRIPTS/path-redact.sh" 2>/dev/null) || return 1
  [[ "${redacted%$'\n'}" == "${text%$'\n'}" ]] || return 1
  return 0
}
