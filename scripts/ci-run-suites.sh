#!/usr/bin/env bash
set -uo pipefail
# ci-run-suites.sh — ejecuta suites exigidas; un skip cuenta como fallo.
#
# Las suites que la PR toca no pueden quedar en verde por saltarse (sin runtime, sin dependencia): si CI las
# exige, un skip es un fallo. Misma regla que el preflight (ci-preflight-clean.sh, comprobación de «ok … # skip»).
#
# Uso: ci-run-suites.sh <suite.bats|suite.py>...
# Salida: 0 si todas pasan sin skip; 1 si alguna falla, salta o no existe (la lista va a stderr y a stdout).

fails=()
for s in "$@"; do
  [[ -f "$s" ]] || { echo "FAIL: AUSENTE: $s no existe y CI la exige"; fails+=("$s"); continue; }
  case "$s" in
    *.bats) out=$(bats --tap "$s" 2>&1); rc=$?
            skipped=false; grep -qE '^ok [0-9]+ .*# skip' <<< "$out" && skipped=true ;;
    # pytest ejecuta tanto las suites unittest como las de funciones/clases sueltas (el job instala pytest);
    # unittest da rc 5 («NO TESTS RAN») con las segundas. Cero tests ejecutados es rc 5 también en pytest: fallo.
    *.py)   out=$(PYTHONPATH="scripts${PYTHONPATH:+:$PYTHONPATH}" "${CI_PYTHON:-python3}" -m pytest -q -rs "$s" 2>&1); rc=$?
            skipped=false; grep -qE '^SKIPPED|[0-9]+ skipped' <<< "$out" && skipped=true ;;
    *)      echo "FAIL: $s no es una suite reconocida"; fails+=("$s"); continue ;;
  esac
  if [[ $rc -ne 0 ]]; then
    echo "FAIL: $s (rc=$rc)"; echo "$out" | tail -n 30; fails+=("$s")
  elif $skipped; then
    echo "FAIL: $s tiene tests con skip; una suite exigida que salta cuenta como fallo"
    grep -E '^ok [0-9]+ .*# skip|^SKIPPED|[0-9]+ skipped' <<< "$out" | head -n 10
    fails+=("$s")
  else
    echo "OK: $s"
  fi
done

[[ ${#fails[@]} -eq 0 ]]
