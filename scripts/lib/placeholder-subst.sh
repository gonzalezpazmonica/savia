#!/usr/bin/env bash
# placeholder-subst.sh — sustituye un marcador {nombre} de una plantilla de
# orden por una REFERENCIA a variable de entorno, nunca por el valor.
#
# Por qué: las plantillas (SAVIA_TTS_CMD, SPEC_WORKER_CMD…) se evalúan con
# eval o bash -c. Meter el valor entrecomillado con printf %q no basta: ante un
# carácter de control %q emite $'…', y si la plantilla ya entrecomilla el
# marcador ("{text}" o '{text}') las comillas de fuera anulan las de %q y
# $(…) se ejecuta (revisión de barridos 2026-11-28). Con una referencia, el
# valor solo aparece por expansión de parámetros, que no se vuelve a analizar.
#
# Según dónde esté el marcador en la plantilla:
#   suelto             {x}  → "$VAR"
#   dentro de "…{x}…"        → ${VAR}        (sigue entre comillas dobles)
#   dentro de '…{x}…'        → '"${VAR}"'    (cierra, expande y reabre)
# Así "{x}" y '{x}' acaban en "${VAR}" y ''"${VAR}"'': un solo argumento literal.
#
# Límite: si la plantilla anida otra shell (bash -c "… {x} …"), la shell de
# fuera expande el valor dentro del guion de la de dentro, que lo vuelve a
# analizar. Para pasar datos a una shell anidada, usar la variable de entorno
# directamente ("\$VAR" dentro del guion anidado), no el marcador.
#
# Uso: placeholder_subst <plantilla> <nombre-sin-llaves> <VARIABLE> [required]
# Con "required", si el marcador no aparece devuelve 1 (y avisa por stderr) en
# vez de devolver la plantilla intacta: un marcador perdido por un cambio de
# plantilla no pasa inadvertido (auditoria 2026-12-17).

placeholder_subst() {
  local s="$1" tok="{$2}" var="$3" req="${4:-}"
  if [[ "$req" == required && "$s" != *"$tok"* ]]; then
    echo "placeholder_subst: falta el marcador requerido $tok en la plantilla" >&2
    return 1
  fi
  local out="" state=n i=0 n=${#s} c
  while (( i < n )); do
    if [[ "${s:i:${#tok}}" == "$tok" ]]; then
      case "$state" in
        n) out+="\"\$$var\"" ;;
        d) out+="\${$var}" ;;
        s) out+="'\"\${$var}\"'" ;;
      esac
      i=$(( i + ${#tok} ))
      continue
    fi
    c="${s:i:1}"
    case "$state" in
      n)
        case "$c" in
          \\) out+="${s:i:2}"; i=$(( i + 2 )); continue ;;
          \") state=d ;;
          \') state=s ;;
        esac ;;
      d)
        case "$c" in
          \\) out+="${s:i:2}"; i=$(( i + 2 )); continue ;;
          \") state=n ;;
        esac ;;
      s)
        [[ "$c" == "'" ]] && state=n ;;
    esac
    out+="$c"
    i=$(( i + 1 ))
  done
  printf '%s' "$out"
}
