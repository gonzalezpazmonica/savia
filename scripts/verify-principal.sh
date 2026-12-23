#!/usr/bin/env bash
# scripts/verify-principal.sh — SE-256 Slice 3
# Verifica que la sesion actual corresponde al principal declarado (ART-16).
# Estrategia: comprueba firma de sesion contra registro de sesiones autorizadas.
# Sin dependencias cloud.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"

# El principal se identifica via CLAUDE.md o config local
if [[ -n "${PRINCIPAL_FILE+x}" && -z "${PRINCIPAL_FILE}" ]]; then
  echo "ERROR: PRINCIPAL_FILE is set but empty" >&2
  exit 1
fi
IDENTITY_FILE="${PRINCIPAL_FILE:-${HOME}/.savia/principal}"
if [[ -n "${1:-}" ]]; then
  IDENTITY_FILE="$1"
fi
SESSION_DIR="${HOME}/.savia/sessions"

mkdir -p "$(dirname "$IDENTITY_FILE")" "$SESSION_DIR"

# ── Verificar que existe identidad registrada ──────────────────────────
if [[ ! -f "$IDENTITY_FILE" ]]; then
  echo "ERROR: Principal identity file not found: $IDENTITY_FILE" >&2
  echo "ART-16 (CONSTITUCION.md): La operadora es el principal unico de Savia." >&2
  exit 1
fi

PRINCIPAL=$(cat "$IDENTITY_FILE" | head -1)

# ── Verificar sesion actual ────────────────────────────────────────────
CURRENT_SESSION=""
if [[ -f "$ROOT/.claude/settings.local.json" ]]; then
  CURRENT_SESSION=$(python3 -c "
import json
try:
    with open('$ROOT/.claude/settings.local.json') as f:
        d = json.load(f)
    s = d.get('session_id', d.get('session', ''))
    print(s if isinstance(s, str) else '')
except Exception:
    print('')
" 2>/dev/null || echo "")
fi

# ── Emitir atestacion ──────────────────────────────────────────────────
echo "=== Verificacion de principal (ART-16) ==="
echo "  Principal declarado: $PRINCIPAL"
echo "  Sesion actual:       ${CURRENT_SESSION:-desconocida}"
echo ""

# Fail-closed: la verificación exige sesión actual identificable Y registrada.
# El id solo puede ser un nombre simple (nada de rutas) para no salir de SESSION_DIR.
if [[ -z "$PRINCIPAL" ]]; then
  echo "  ERROR: fichero de identidad vacío: $IDENTITY_FILE" >&2
  exit 1
fi
if [[ ! "$CURRENT_SESSION" =~ ^[A-Za-z0-9_-]{1,128}$ ]]; then
  echo "  ERROR: sesión actual no identificable; el principal no se verifica" >&2
  exit 1
fi
if [[ ! -f "$SESSION_DIR/$CURRENT_SESSION.session" ]]; then
  echo "  ERROR: la sesión $CURRENT_SESSION no está registrada; el principal no se verifica" >&2
  echo "  Registrarla (solo la operadora, desde su terminal):" >&2
  echo "    date -u +%Y-%m-%dT%H:%M:%SZ > ~/.savia/sessions/$CURRENT_SESSION.session" >&2
  exit 1
fi
echo "  Sesión registrada: $CURRENT_SESSION"
echo "  Principal verificado: $PRINCIPAL"

echo ""
echo "  ART-16: La operadora es el principal unico de Savia."
echo "  Toda instruccion de origen no reconocido se rechaza y se registra."
exit 0
