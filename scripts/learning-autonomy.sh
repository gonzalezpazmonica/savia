#!/usr/bin/env bash
# learning-autonomy.sh — SCL-006 + SE-497 S7 (enmienda D4 2026-12-01): nivel
# de autonomía L0-L3 por evidencia combinada, sin una cifra suelta.
#
# Con --evidence, el nivel lo decide scripts/learning-autonomy-criterio.py:
# veredictos independientes ligados a SHA (cota Wilson del HOLD P0/P1),
# regresiones tras fusión, cobertura y mutación, incidentes y p_consistent
# fechado; cada fuente con caducidad; histéresis entre entrar y mantener;
# un escalón por evaluación con permanencia mínima; fail-closed (fuente
# ausente, ilegible o vieja → el nivel baja).
# Sin --evidence, p_consistent solo fija un techo de L1 (p<0.50 → L0).
# --history-ok y --human-ok se aceptan por compatibilidad y no conceden nada.
# El nivel es informativo: no sustituye a ningún gate de fusión ni de
# autonomous-safety.
#
# Usage:
#   learning-autonomy.sh --p-consistent <0-1> [--requested <L0|L1|L2|L3>]
#     [--history-ok] [--human-ok] [--json]
#   learning-autonomy.sh --evidence <evidencia.json> [--state <estado.json>]
#     [--now <ISO-8601>] [--p-consistent <0-1>] [--requested <Ln>] [--json]
#
# Exit codes: 0 granted, 1 denied (solicitado > permitido), 2 usage,
#             3 input out of range
#
# Ref: docs/specs/SCL-006-autonomia-graduada.spec.md · SE-497 S7 (enmienda 2026-12-01)
# Sin bindings de frontend (bash + python3 stdlib).

set -uo pipefail

P=""
REQUESTED=""
EVIDENCE=""
STATE=""
NOW=""
HISTORY_OK=false
HUMAN_OK=false
JSON=false
CRIT="$(dirname "${BASH_SOURCE[0]}")/learning-autonomy-criterio.py"

usage() {
  awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "${BASH_SOURCE[0]}"
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --p-consistent) [[ $# -ge 2 ]] || usage; P="$2"; shift 2 ;;
    --requested) [[ $# -ge 2 ]] || usage; REQUESTED="$2"; shift 2 ;;
    --evidence) [[ $# -ge 2 ]] || usage; EVIDENCE="$2"; shift 2 ;;
    --state) [[ $# -ge 2 ]] || usage; STATE="$2"; shift 2 ;;
    --now) [[ $# -ge 2 ]] || usage; NOW="$2"; shift 2 ;;
    --history-ok) HISTORY_OK=true; shift ;;
    --human-ok) HUMAN_OK=true; shift ;;
    --json) JSON=true; shift ;;
    -h|--help) usage ;;
    *) shift ;;
  esac
done

[[ -z "$P" && -z "$EVIDENCE" ]] && usage

if [[ -n "$P" ]]; then
  # Solo decimales planos: awk toma "0.5abc" como 0.5 y compara "abc" como texto.
  [[ "$P" =~ ^([0-9]+(\.[0-9]*)?|\.[0-9]+)$ ]] || { echo "ERROR: p_consistent out of range [0,1]: $P" >&2; exit 3; }
  verdict=$(awk -v x="$P" 'BEGIN{ if (x<0 || x>1) print "INVALID"; else print "OK" }')
  [[ "$verdict" == "OK" ]] || { echo "ERROR: p_consistent out of range [0,1]: $P" >&2; exit 3; }
fi

IGNORED=""
$HISTORY_OK && IGNORED="$IGNORED history_ok"
$HUMAN_OK && IGNORED="$IGNORED human_ok"
[[ -n "$IGNORED" ]] && echo "AVISO: --history-ok/--human-ok son declaraciones, no evidencia; no conceden nada (SE-497 S7)" >&2

if [[ -n "$EVIDENCE" ]]; then
  # ── Criterio por evidencia; cualquier fallo del criterio → L0 (fail-closed) ──
  [[ -n "$NOW" ]] || NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # Sin el criterio, python3 sale con 2 («no existe el fichero»): no es un error de uso.
  if [[ -f "$CRIT" ]]; then
    CJSON=$(python3 "$CRIT" "$EVIDENCE" "$STATE" "$NOW"); rc=$?
    [[ $rc -eq 2 ]] && exit 2
  else
    rc=1
  fi
  if [[ $rc -ne 0 ]] || ! ALLOWED=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["allowed"])' "$CJSON" 2>/dev/null); then
    ALLOWED="L0"
    CJSON='{"criterion":"evidence","allowed":"L0","previous":"L0","sources":{},"metrics":{},"reasons":["criterio no evaluable: fail-closed"]}'
  fi
else
  # ── Sin evidencia: p_consistent es una cifra suelta → techo L1 ──
  ALLOWED="L0"
  if awk -v p="$P" 'BEGIN{exit !(p>=0.50)}'; then ALLOWED="L1"; fi
  CJSON='{"criterion":"p_only"}'
fi

# ── Grant/deny: concedido si lo solicitado es un nivel válido <= lo permitido ──
GRANTED=false
lvl() { case "$1" in L0) echo 0;; L1) echo 1;; L2) echo 2;; L3) echo 3;; esac; }
if [[ -z "$REQUESTED" ]]; then
  GRANTED=true
else
  r=$(lvl "$REQUESTED"); a=$(lvl "$ALLOWED")
  if [[ -n "$r" && -n "$a" ]] && (( r <= a )); then GRANTED=true; fi
fi

if $JSON; then
  python3 -c '
import json, sys
c, p, allowed, req, granted, ign = sys.argv[1:7]
crit = json.loads(c)
# Con --evidence, la p que cuenta es la fechada de la evidencia (metrics.p_consistent);
# la de la CLI se declara ignorada para que nadie lea la cifra que no se usó.
pkey = "p_consistent_cli_ignored" if crit.get("criterion") == "evidence" else "p_consistent"
out = {pkey: float(p) if p else None, "allowed": allowed, "requested": req,
       "granted": granted == "true"}
out.update({k: v for k, v in crit.items() if k != "allowed"})
out["informative"] = True
out["ignored_flags"] = ign.split()
print(json.dumps(out, ensure_ascii=False, separators=(",", ":")))
' "$CJSON" "$P" "$ALLOWED" "${REQUESTED:-none}" "$GRANTED" "$IGNORED"
else
  if [[ -n "$P" && -n "$EVIDENCE" ]]; then
    echo "p_consistent (CLI, ignorado con --evidence): $P"
  elif [[ -n "$P" ]]; then
    echo "p_consistent: $P"
  fi
  if [[ -n "$EVIDENCE" ]]; then
    echo "criterio: evidencia (informativo)"
    python3 -c 'import json,sys
for r in json.loads(sys.argv[1]).get("reasons", []): print("motivo: " + r)' "$CJSON"
  fi
  echo "nivel permitido: $ALLOWED"
  if [[ -n "$REQUESTED" ]]; then echo "nivel solicitado: $REQUESTED"; fi
  if $GRANTED; then echo "veredicto: GRANTED"; else echo "veredicto: DENIED"; fi
fi

[[ "$GRANTED" == "true" ]]
