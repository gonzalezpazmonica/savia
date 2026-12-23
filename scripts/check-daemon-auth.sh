#!/usr/bin/env bash
# check-daemon-auth.sh
# SPEC-SH02 — Deteccion proactiva de expiracion de auth en browser-daemon
#
# Lee ~/.savia/outlook-inbox/{alias}-status.json para account1 y account2.
# Exit codes:
#   0 → ambos daemons OK (status=running y ts <30 min).
#   1 → alguno needs_auth / session_expired / error.
#   2 → fichero(s) missing (tratar como needs_auth).
#   3 → stale (ts >30 min, ausente, inválido o en el futuro, o `pid` muerto,
#       con status=running). Un fichero que no es JSON válido es corrupto (1).
# El campo es `ts` (UTC con sufijo Z; sin sufijo se lee como hora local);
# `last_check` se acepta por compatibilidad.
# Salida JSON estructurada en stdout y lineas human-readable en stderr.

set -u

STATUS_DIR="${SAVIA_DAEMON_STATUS_DIR:-$HOME/.savia/outlook-inbox}"
STALE_THRESHOLD_SECONDS="${SAVIA_STALE_THRESHOLD_SECONDS:-1800}"  # 30 min
# El valor entra en aritmética: un subíndice de array ejecutaría órdenes. Lo que no sea entero, 30 min.
[[ "$STALE_THRESHOLD_SECONDS" =~ ^(0|[1-9][0-9]*)$ ]] || STALE_THRESHOLD_SECONDS=1800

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

  # JSON de verdad: lo que no parsea como objeto, o trae un status raro, es
  # corrupto. El daemon escribe `ts`; `last_check` se acepta por compatibilidad.
  fields=$(python3 -I - "$file" 2>/dev/null <<'PYEOF'
import json, re, sys

with open(sys.argv[1], encoding="utf-8") as fh:
    data = json.load(fh)
status = data.get("status")
if not isinstance(status, str) or not re.fullmatch(r"[a-z_]+", status):
    sys.exit(1)
ts = data.get("ts") or data.get("last_check")
ts = ts if isinstance(ts, str) and re.fullmatch(r"[0-9T:.+Z-]+", ts) else "-"
pid = data.get("pid")
if pid is None:
    pid = "-"
elif type(pid) is not int or pid <= 0:
    sys.exit(1)
print(status, ts, pid)
PYEOF
  ) || fields=""
  status="" last_check="" pid="-"
  [ -n "$fields" ] && read -r status last_check pid <<< "$fields"
  [ "$last_check" = "-" ] && last_check=""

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

  # Con pid anotado, un proceso que ya no existe no cuenta como vivo (los
  # estados sin pid, de daemons anteriores, se juzgan solo por antigüedad).
  dead=0
  if [ "$pid" != "-" ] && ! kill -0 "$pid" 2>/dev/null; then dead=1; fi

  if [ "$status" = "running" ]; then
    # Stale: proceso muerto, antiguo, o timestamp ausente/inválido (null).
    if [ "$dead" -eq 1 ] || [ "$age_minutes" = "null" ] || [ "$age_minutes" -gt $(( STALE_THRESHOLD_SECONDS / 60 )) ]; then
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
# 2 missing > 1 needs_auth > 3 stale > 0 ok
if [ $any_missing -eq 1 ]; then
  exit 2
fi
if [ $any_needs_auth -eq 1 ]; then
  exit 1
fi
if [ $any_stale -eq 1 ]; then
  exit 3
fi
exit 0
