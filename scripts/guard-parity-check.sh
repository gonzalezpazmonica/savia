#!/usr/bin/env bash
# guard-parity-check.sh — paridad de veredictos bash↔TS en CI (SE-510 D3.5, AC-7; enmienda 2026-12-01).
#
# Corre la misma batería de órdenes contra los hooks bash de .claude/settings.json y contra
# BEFORE_GUARDS (los guards TS de OpenCode) con scripts/ablation_kernel.py guard-corpus --ts,
# y falla si los veredictos difieren. No es un runner nuevo: solo decide sobre sus recibos.
#
#   corpus de órdenes legítimas (config/guard-allow-corpus.json): falla si bash y TS difieren.
#     Sus bloqueos falsos los juzga su propia suite (tests/test-se510-guard-allow-corpus.bats).
#   corpus de paridad (config/guard-parity-corpus.json, evasiones reales de #1237-#1241):
#     falla con cualquier resultado distinto de PASS (veredicto distinto entre motores o del esperado).
#
# Uso: guard-parity-check.sh [--out DIR] [--corpus FICHERO]... [--ts-entry MODULO.ts]
#   --corpus sustituye los dos corpus por defecto y exige PASS en cada uno.
#   --ts-entry usa otro módulo que exporte BEFORE_GUARDS (tests de mutación).
# Fallo cerrado: sin bun, sin corpus, recibo ilegible o runner inválido → exit 2 con el motivo.
# Salida: 0 paridad; 1 discrepancia o resultado distinto de PASS; 2 no se pudo medir.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT=""
TS_ENTRY=()
CORPORA=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT="${2:-}"; shift 2 ;;
    --corpus) CORPORA+=("${2:-}"); shift 2 ;;
    --ts-entry) TS_ENTRY=(--ts-entry "${2:-}"); shift 2 ;;
    *) echo "PARIDAD: FALLO argumento desconocido: $1" >&2; exit 2 ;;
  esac
done

if ! command -v bun >/dev/null 2>&1 && [[ ! -x "${HOME:-}/.bun/bin/bun" ]]; then
  echo "PARIDAD: FALLO bun no disponible: los guards TS no se pueden ejecutar y la paridad no se mide" >&2
  exit 2
fi

if [[ -z "$OUT" ]]; then
  OUT="$(mktemp -d)"
fi
mkdir -p "$OUT" || { echo "PARIDAD: FALLO no se puede crear $OUT" >&2; exit 2; }

# Cada entrada: nombre|fichero de corpus («-» = el de por defecto del runner)|modo (parity|strict)
JOBS=()
if [[ ${#CORPORA[@]} -eq 0 ]]; then
  JOBS=("permitidas|-|parity" "paridad|$ROOT/config/guard-parity-corpus.json|strict")
else
  for i in "${!CORPORA[@]}"; do
    JOBS+=("corpus$i|${CORPORA[$i]}|strict")
  done
fi

status=0
for job in "${JOBS[@]}"; do
  IFS='|' read -r name corpus mode <<<"$job"
  args=(guard-corpus --ts --root "$ROOT" --out "$OUT/$name" "${TS_ENTRY[@]}")
  if [[ "$corpus" != "-" ]]; then
    if [[ ! -f "$corpus" ]]; then
      echo "PARIDAD: FALLO corpus inexistente: $corpus" >&2
      exit 2
    fi
    args+=(--corpus "$corpus")
  fi
  rc=0
  python3 "$ROOT/scripts/ablation_kernel.py" "${args[@]}" >"$OUT/$name.log" 2>&1 || rc=$?
  receipt="$OUT/$name/se510-guard-corpus-receipt.json"
  if [[ $rc -eq 2 || ! -f "$receipt" ]]; then
    echo "PARIDAD: FALLO $name no se pudo medir (rc=$rc): $(tail -n 3 "$OUT/$name.log")" >&2
    exit 2
  fi
  summary=$(python3 - "$receipt" "$mode" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
mism = r.get("parity_mismatches")
if not r.get("ts_compared") or not isinstance(mism, list):
    print("ERROR recibo sin comparación TS"); sys.exit(2)
ok = not mism and (sys.argv[2] == "parity" or r.get("decision") == "PASS")
print(("OK" if ok else "FALLO") + f" decision={r.get('decision')} discrepancias={mism}"
      f" falsos_permisos={r.get('false_allows')} falsos_bloqueos={r.get('false_blocks')}"
      f" ts_falsos_bloqueos={r.get('ts_false_blocks')}")
sys.exit(0 if ok else 1)
PY
  ) ; src=$?
  echo "PARIDAD $name: $summary"
  if [[ $src -eq 2 ]]; then
    exit 2
  elif [[ $src -ne 0 ]]; then
    status=1
  fi
done

if [[ $status -eq 0 ]]; then
  echo "PARIDAD: OK (bash = TS en ${#JOBS[@]} corpus; recibos en $OUT)"
else
  echo "PARIDAD: FALLO veredictos distintos entre bash y TS (recibos en $OUT)"
fi
exit "$status"
