#!/usr/bin/env bash
# ado-approve.sh — aprobación humana de una escritura pendiente en Azure DevOps (Rule 3).
#   bash scripts/ado-approve.sh --init     crea el par de claves (passphrase doble, solo en TTY)
#   bash scripts/ado-approve.sh <id>       muestra la operación y firma con tu passphrase
# La aprobación es una firma Ed25519 con la clave privada cifrada: un proceso sin la passphrase
# (agente, CI, pipe, PTY simulado) no puede producirla. Exige /dev/tty.
# --init es un paso que hace solo la persona, en su terminal: quien lo ejecute fija la clave de
# confianza. Se rechaza bajo un agente (entorno o ancestro; ado_agent_context en ado-confirm.sh).
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/ado-confirm.sh
source "$SCRIPT_DIR/lib/ado-confirm.sh"
arg="${1:-}"
{ exec 3</dev/tty; } 2>/dev/null && [[ -t 3 ]] || { echo "Error: se necesita un terminal interactivo; un proceso sin TTY no puede aprobar." >&2; exit 4; }
kdir="$(ado_approver_dir)"
if [[ "$arg" == "--init" ]]; then
  if ado_agent_context; then
    echo "Error: --init no puede ejecutarlo un agente ni un proceso bajo un agente: fija la clave de confianza y lo hace solo la persona, en su propia terminal fuera de la sesión del agente." >&2
    exit 5
  fi
  [[ -e "$kdir/key.pem" ]] && { echo "Ya existe $kdir/key.pem; no se sobrescribe." >&2; exit 1; }
  printf 'Nueva passphrase: ' >&2; read -rs p1 <&3; echo >&2
  printf 'Repítela: ' >&2; read -rs p2 <&3; echo >&2
  [[ -n "$p1" && "$p1" == "$p2" ]] || { echo "Passphrase vacía o distinta." >&2; exit 1; }
  mkdir -p "$kdir" && chmod 700 "$kdir"
  ADO_PP="$p1" openssl genpkey -algorithm ed25519 -aes-256-cbc -pass env:ADO_PP -out "$kdir/key.pem" 2>/dev/null \
    && ADO_PP="$p1" openssl pkey -in "$kdir/key.pem" -passin env:ADO_PP -pubout -out "$kdir/pub.pem" 2>/dev/null \
    || { echo "No se pudo generar la clave." >&2; exit 1; }
  chmod 600 "$kdir/key.pem"; echo "Clave creada en $kdir" >&2; exit 0
fi
id="$arg"
[[ "$id" =~ ^[0-9a-f]{16}$ ]] || { echo "Uso: ado-approve.sh --init | <id de 16 hex>" >&2; exit 2; }
dir="$(ado_approval_dir)"
[[ -f "$dir/pending-$id" ]] || { echo "No hay operación pendiente con id $id" >&2; exit 1; }
[[ -f "$kdir/key.pem" ]] || { echo "Sin clave de aprobador: ejecuta antes ado-approve.sh --init" >&2; exit 1; }
op="$(head -n1 "$dir/pending-$id")"; nonce="$(sed -n 2p "$dir/pending-$id")"
echo "Operación a escribir en Azure DevOps:" >&2
echo "  $op" >&2
printf 'Passphrase para aprobar (vacío = rechazar): ' >&2
read -rs pp <&3; echo >&2
[[ -n "$pp" ]] || { echo "No aprobada." >&2; exit 1; }
msg="$(mktemp)"; printf '%s\n%s' "$op" "$nonce" > "$msg"
if ADO_PP="$pp" openssl pkeyutl -sign -inkey "$kdir/key.pem" -passin env:ADO_PP -rawin -in "$msg" -out "$dir/ok-$id.sig" 2>/dev/null; then
  echo "Aprobada (un solo uso, caduca en ${ADO_APPROVAL_TTL:-900} s). Relanza la orden." >&2
else
  echo "Passphrase incorrecta; no aprobada." >&2; unlink "$msg"; exit 1
fi
unlink "$msg"
