#!/usr/bin/env bash
# ado-confirm.sh — puerta de confirmación para escrituras en Azure DevOps (Rule 3).
# Uso: ado_confirm_gate "<operación en una línea>"  (return 0 = confirmada, 1 = falta/ no coincide)
# El token (AZDEVOPS_CONFIRM) es el hash de ESA operación: la persona ve qué se va a escribir,
# la confirma y relanza con el token. Un token vale solo para la operación que lo generó.
# LÍMITE CONOCIDO: el token se imprime en el stderr del mismo proceso que llama, así que un agente
# puede leerlo y relanzar sin humano. La puerta obliga a dos pasos y liga el token a la operación,
# pero no prueba que la persona intervino: la Rule 3 sigue exigiendo que el agente pregunte.
# Endurecerlo (token por TTY o fichero fuera del alcance del agente) es una decisión de diseño aparte.
# Los campos de la operación se unen con espacios: dos operaciones con espacios en la ruta pueden colisionar.

ado_confirm_token() {
  python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.argv[1].encode()).hexdigest()[:12])' "$1"
}

ado_confirm_gate() {
  local op="$1" tok
  tok="$(ado_confirm_token "$op")" || { echo "Error: no se pudo calcular el token de confirmación" >&2; return 1; }
  [[ -n "$tok" && "${AZDEVOPS_CONFIRM:-}" == "$tok" ]] && return 0
  {
    echo "CONFIRMACIÓN REQUERIDA (Rule 3): escritura en Azure DevOps no ejecutada."
    echo "Operación: $op"
    echo "Si la persona la aprueba, relanza con: AZDEVOPS_CONFIRM=$tok"
  } >&2
  return 1
}
