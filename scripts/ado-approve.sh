#!/usr/bin/env bash
# ado-approve.sh — aprobación humana de una escritura pendiente en Azure DevOps (Rule 3).
# Uso: bash scripts/ado-approve.sh <id>   (el id lo imprime la puerta ado_confirm_gate)
# Exige terminal de control: sin TTY (agente, CI, pipe) no aprueba.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/ado-confirm.sh
source "$SCRIPT_DIR/lib/ado-confirm.sh"
id="${1:-}"
[[ "$id" =~ ^[0-9a-f]{16}$ ]] || { echo "Uso: ado-approve.sh <id de 16 hex>" >&2; exit 2; }
dir="$(ado_approval_dir)"
[[ -f "$dir/pending-$id" ]] || { echo "No hay operación pendiente con id $id" >&2; exit 1; }
exec 3</dev/tty 2>/dev/null || { echo "Error: se necesita un terminal interactivo; un proceso sin TTY no puede aprobar." >&2; exit 4; }
[[ -t 3 ]] || { echo "Error: /dev/tty no es un terminal." >&2; exit 4; }
op="$(cat "$dir/pending-$id")"
echo "Operación a escribir en Azure DevOps:" >&2
echo "  $op" >&2
printf 'Teclea «si» para aprobar: ' >&2
read -r ans <&3
if [[ "$ans" == "si" || "$ans" == "sí" ]]; then
  printf '%s' "$op" > "$dir/ok-$id" && unlink "$dir/pending-$id"
  echo "Aprobada (un solo uso, caduca en ${ADO_APPROVAL_TTL:-900} s). Relanza la orden." >&2
else
  echo "No aprobada." >&2; exit 1
fi
