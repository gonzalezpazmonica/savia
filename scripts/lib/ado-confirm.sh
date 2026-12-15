#!/usr/bin/env bash
# ado-confirm.sh — puerta de confirmación para escrituras en Azure DevOps (Rule 3).
# Uso: ado_confirm_gate "<operación en una línea>"  (return 0 = aprobada, 1 = falta aprobación)
# Flujo: la puerta NO imprime ningún secreto que autorice la escritura. Registra la operación
# pendiente y pide a la persona que ejecute `bash scripts/ado-approve.sh <id>` en SU terminal.
# Ese script exige un TTY de control (/dev/tty), muestra la operación y pide teclear «si»;
# solo entonces crea la aprobación, de un solo uso y con caducidad (ADO_APPROVAL_TTL, 900 s).
# Un proceso sin terminal (agente, CI, pipe) no puede aprobar.
# LÍMITE CONOCIDO: el agente corre con el mismo usuario del sistema y podría escribir el fichero
# de aprobación a mano; la puerta lo impide por la vía normal, no frente a un agente hostil.
# Los campos de la operación se unen con espacios: dos operaciones con espacios en la ruta pueden colisionar.

ado_approval_dir() { printf '%s' "${AZDEVOPS_APPROVAL_DIR:-${HOME:-/tmp}/.savia/ado-approvals}"; }

ado_confirm_token() {
  python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:16])' "$1"
}

# Consume la aprobación ok-<id>: 0 si existe, es reciente y coincide con la operación; siempre la borra.
ado_approval_consume() {
  python3 - "$1" "$2" "${ADO_APPROVAL_TTL:-900}" <<'PY'
import os, sys, time
path, op, ttl = sys.argv[1], sys.argv[2], int(sys.argv[3])
try:
    fresh = time.time() - os.stat(path).st_mtime <= ttl
    same = open(path, encoding="utf-8").read() == op
    os.unlink(path)
except OSError:
    sys.exit(1)
sys.exit(0 if fresh and same else 1)
PY
}

ado_confirm_gate() {
  local op="$1" tok dir
  tok="$(ado_confirm_token "$op")" || { echo "Error: no se pudo calcular el identificador de la operación" >&2; return 1; }
  [[ -n "$tok" ]] || return 1
  dir="$(ado_approval_dir)"
  ado_approval_consume "$dir/ok-$tok" "$op" && return 0
  mkdir -p "$dir" && printf '%s' "$op" > "$dir/pending-$tok" 2>/dev/null
  {
    echo "CONFIRMACIÓN REQUERIDA (Rule 3): escritura en Azure DevOps no ejecutada."
    echo "Operación: $op"
    echo "La persona debe aprobarla en su terminal: bash scripts/ado-approve.sh $tok"
    echo "y después relanzar esta misma orden."
  } >&2
  return 1
}
