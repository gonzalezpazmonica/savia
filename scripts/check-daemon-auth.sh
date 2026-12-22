#!/usr/bin/env bash
# check-daemon-auth.sh
# SPEC-SH02 — Deteccion proactiva de expiracion de auth en browser-daemon
#
# Lee ~/.savia/outlook-inbox/{alias}-status.json para account1 y account2.
# Exit codes:
#   0 → ambos daemons OK (status=running y ts <30 min).
#   1 → alguno needs_auth / session_expired / error.
#   2 → fichero(s) missing (tratar como needs_auth), o configuración inválida:
#       SAVIA_STALE_THRESHOLD_SECONDS rechazado (el JSON sale igualmente, con el
#       umbral por defecto) o falta lib/uint.sh (sin JSON).
#   3 → stale (ts >30 min, ausente, inválido o en el futuro, con status=running).
# El campo es `ts` (UTC con sufijo Z; sin sufijo se lee como hora local);
# `last_check` se acepta por compatibilidad.
# Salida JSON estructurada en stdout y lineas human-readable en stderr.

set -u
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh" || exit 2

STATUS_DIR="${SAVIA_DAEMON_STATUS_DIR:-$HOME/.savia/outlook-inbox}"
STALE_THRESHOLD_SECONDS="${SAVIA_STALE_THRESHOLD_SECONDS:-1800}"  # 30 min
bad_config=0
# En subshell: un umbral rechazado no corta antes del JSON (lo lee project-update.py
# para saltar las cuentas sin auth). Se evalúa con 1800 y se sale 2 al final.
if ! (require_uint SAVIA_STALE_THRESHOLD_SECONDS "$STALE_THRESHOLD_SECONDS"); then
  STALE_THRESHOLD_SECONDS=1800
  bad_config=1
fi

ACCOUNTS=("account1" "account2")

# Estado agregado
any_needs_auth=0
any_missing=0
any_stale=0

declare -A acct_status
declare -A acct_age_minutes
declare -A acct_action

now_epoch=$(date -u +%s)

iso8601_to_epoch() {
  local iso="$1"
  case "$iso" in
    *Z|*+00:00)
      # UTC explícito (lo que escribe el daemon actual).
      local clean="${iso%Z}"
      clean="${clean%+00:00}"
      date -u -d "$clean" +%s 2>/dev/null || echo ""
      ;;
    *)
      # Sin sufijo: hora local (lo que escribían los daemons anteriores).
      date -d "$iso" +%s 2>/dev/null || echo ""
      ;;
  esac
}

# Margen tolerado para un ts "del futuro" (desfase de reloj), en segundos.
FUTURE_SKEW_SECONDS=300

for alias in "${ACCOUNTS[@]}"; do
  file="$STATUS_DIR/${alias}-status.json"
  relaunch_cmd="python scripts/browser-daemon.py ${alias} --auth"

  if [ ! -f "$file" ]; then
    acct_status[$alias]="missing"
    acct_age_minutes[$alias]="null"
    acct_action[$alias]="$relaunch_cmd"
    any_missing=1
    printf '%s MISSING  %s\n' "$alias" "$relaunch_cmd" >&2
    continue
  fi

  # Leer JSON sin jq (minima dependencia)
  content=$(cat "$file" 2>/dev/null | tr -d '\r')
  status=$(printf '%s' "$content" | sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
  # El daemon escribe `ts`; `last_check` se acepta por compatibilidad.
  last_check=$(printf '%s' "$content" | sed -n 's/.*"ts"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
  if [ -z "$last_check" ]; then
    last_check=$(printf '%s' "$content" | sed -n 's/.*"last_check"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
  fi

  if [ -z "$status" ]; then
    acct_status[$alias]="corrupt"
    acct_age_minutes[$alias]="null"
    acct_action[$alias]="$relaunch_cmd"
    any_needs_auth=1
    printf '%s CORRUPT  %s\n' "$alias" "$relaunch_cmd" >&2
    continue
  fi

  age_minutes="null"
  if [ -n "$last_check" ]; then
    last_epoch=$(iso8601_to_epoch "$last_check")
    if [ -n "$last_epoch" ]; then
      age_seconds=$(( now_epoch - last_epoch ))
      # ts en el futuro más allá del margen: no es fiable, se trata como inválido.
      if [ "$age_seconds" -ge $(( -FUTURE_SKEW_SECONDS )) ]; then
        [ "$age_seconds" -lt 0 ] && age_seconds=0
        age_minutes=$(( age_seconds / 60 ))
      fi
    fi
  fi

  if [ "$status" = "running" ]; then
    # Stale: antiguo, o timestamp ausente/inválido (age_minutes=null).
    if [ "$age_minutes" = "null" ] || [ "$age_minutes" -gt $(( STALE_THRESHOLD_SECONDS / 60 )) ]; then
      acct_status[$alias]="stale"
      acct_age_minutes[$alias]="$age_minutes"
      acct_action[$alias]="$relaunch_cmd"
      any_stale=1
      printf '%s STALE    age=%smin %s\n' "$alias" "$age_minutes" "$relaunch_cmd" >&2
      [ "$age_minutes" = "null" ] && printf '%s sin timestamp valido (ts)\n' "$alias" >&2
    else
      acct_status[$alias]="ok"
      acct_age_minutes[$alias]="$age_minutes"
      acct_action[$alias]="none"
      printf '%s OK       age=%smin\n' "$alias" "$age_minutes" >&2
    fi
  else
    # needs_auth, session_expired, error
    acct_status[$alias]="$status"
    acct_age_minutes[$alias]="$age_minutes"
    acct_action[$alias]="$relaunch_cmd"
    any_needs_auth=1
    printf '%s %s  %s\n' "$alias" "$(echo $status | tr '[:lower:]' '[:upper:]')" "$relaunch_cmd" >&2
  fi
done

# Construir JSON estructurado en stdout
printf '{"accounts":{'
first=1
for alias in "${ACCOUNTS[@]}"; do
  if [ $first -eq 0 ]; then printf ','; fi
  first=0
  age="${acct_age_minutes[$alias]}"
  printf '"%s":{"status":"%s","age_minutes":%s,"action":"%s"}' \
    "$alias" "${acct_status[$alias]}" "$age" "${acct_action[$alias]}"
done
printf '}}\n'

# Precedencia de exit codes (del spec):
# 2 config inválida o missing > 1 needs_auth > 3 stale > 0 ok
if [ $bad_config -eq 1 ] || [ $any_missing -eq 1 ]; then
  exit 2
fi
if [ $any_needs_auth -eq 1 ]; then
  exit 1
fi
if [ $any_stale -eq 1 ]; then
  exit 3
fi
exit 0
