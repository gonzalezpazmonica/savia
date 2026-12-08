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
#     Excepción declarada: un caso con «ts_expect»: "BLOCK" y «asymmetry» {reason, ref} admite que TS
#     sea más estricto que bash. Hoy solo la usan los casos PAR-tsonly-*: órdenes reales con tubería o
#     redirección (`git rebase origin/main 2>&1 | tail`) que el respaldo sin anclar de TS bloquea y el
#     de bash no, porque bash solo lo aplica al texto de los echo/printf. Ese texto, cuando puede
#     ejecutarse (PAR-exec-*), bloquea en los dos. Si una asimetría declarada deja de darse, o se
#     declara en el otro sentido (TS más permisivo), el gate falla.
#   Sin --out usa un directorio temporal propio y lo borra al salir.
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
    --out|--corpus|--ts-entry)
      # Sin valor, `shift 2` falla sin avanzar y el while gira para siempre (revisión Codex #1775 P2).
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "PARIDAD: FALLO $1 exige un valor" >&2; exit 2
      fi
      case "$1" in
        --out) OUT="$2" ;;
        --corpus) CORPORA+=("$2") ;;
        --ts-entry) TS_ENTRY=(--ts-entry "$2") ;;
      esac
      shift 2 ;;
    *) echo "PARIDAD: FALLO argumento desconocido: $1" >&2; exit 2 ;;
  esac
done

if ! command -v bun >/dev/null 2>&1 && [[ ! -x "${HOME:-}/.bun/bin/bun" ]]; then
  echo "PARIDAD: FALLO bun no disponible: los guards TS no se pueden ejecutar y la paridad no se mide" >&2
  exit 2
fi

if [[ -z "$OUT" ]]; then
  # Directorio propio: se borra al salir (en local /tmp va justo de inodos). Con --out los recibos se quedan.
  OUT="$(mktemp -d)" || { echo "PARIDAD: FALLO no se puede crear el directorio temporal" >&2; exit 2; }
  # shellcheck source=lib/path-contain.sh
  source "$ROOT/scripts/lib/path-contain.sh"
  # L13: el borrado recursivo con variable pasa por safe_rm_rf (raíz = el directorio padre de mktemp).
  trap 'safe_rm_rf "$(dirname -- "$OUT")" "$OUT"' EXIT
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
  summary=$(python3 - "$receipt" "$mode" "$corpus" <<'PY'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
mode, corpus = sys.argv[2], sys.argv[3]
mism = r.get("parity_mismatches")
if not r.get("ts_compared") or not isinstance(mism, list):
    print("ERROR recibo sin comparación TS"); sys.exit(2)
# Asimetrías declaradas: casos con «ts_expect» y «asymmetry» {reason, ref}. Solo se admite que TS sea
# más estricto (bash ALLOW esperado, TS BLOCK); nunca que TS deje pasar lo que bash bloquea.
decl = {}
if corpus != "-":
    for c in json.load(open(corpus, encoding="utf-8")).get("cases", []):
        if "ts_expect" in c or "asymmetry" in c:
            decl[c["id"]] = c
errors, accepted = [], []
for c in r.get("cases", []):
    d = decl.get(c["id"])
    if d is None:
        continue
    a = d.get("asymmetry") or {}
    if d.get("ts_expect") != "BLOCK" or c["expected"] != "ALLOW" or not a.get("reason") or not a.get("ref"):
        errors.append(f"asimetría no admitida (solo TS más estricto, con reason y ref): {c['id']}")
    elif c["observed"] != c["expected"] or c.get("ts", {}).get("observed") != d["ts_expect"]:
        errors.append(f"asimetría declarada que no se da (bash={c['observed']} ts={c.get('ts', {}).get('observed')}): {c['id']}")
    else:
        accepted.append(c["id"])
mism = [m for m in mism if m.split(":", 1)[0] not in accepted]
tsfb = [i for i in r.get("ts_false_blocks", []) if i not in accepted]
bash_ok = bool(r.get("cases")) and all(c["verdict"] == "MATCH" for c in r["cases"])
ok = not mism and not errors and (mode == "parity" or (bash_ok and not tsfb))
label = "FALLO" if not ok else "OK solo paridad (sus bloqueos falsos los juzga tests/test-se510-guard-allow-corpus.bats)" \
    if mode == "parity" else "OK"
print(f"{label} decision={r.get('decision')} discrepancias={mism}"
      f" falsos_permisos={r.get('false_allows')} falsos_bloqueos={r.get('false_blocks')}"
      f" ts_falsos_bloqueos={tsfb} asimetrías_declaradas={accepted}"
      + "".join(f"\n  {e}" for e in errors))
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

where="recibos en $OUT"
[[ -n "$(trap -p EXIT)" ]] && where="recibos no conservados; --out DIR para guardarlos"
if [[ $status -eq 0 ]]; then
  echo "PARIDAD: OK (bash = TS en ${#JOBS[@]} corpus; $where)"
else
  echo "PARIDAD: FALLO veredictos distintos entre bash y TS ($where)"
fi
exit "$status"
