#!/usr/bin/env bats
# tests/test-csc-cascada.bats — SE-557 P2: experimento prerregistrado de cascada de modelos.
# Ref: scripts/csc-cascada.py. Datos sintéticos generados en cada test. Safety: solo lectura.

SCRIPT="scripts/csc-cascada.py"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  T="$BATS_TEST_TMPDIR/trazas"; C="$BATS_TEST_TMPDIR/cadenas"; PRE="$BATS_TEST_TMPDIR/pre.json"
  mkdir -p "$T" "$C"
  prerreg 3
}

prerreg() { # n_min [fecha]
  printf '{"fecha": "%s", "n_min": %s, "remuestreos": 200, "semilla": 557, "margen_no_inferioridad": 0.1, "tipos": [["auditoria", "^aud"], ["otro", "."]]}\n' \
    "${2:-2026-01-01T00:00:00+01:00}" "$1" > "$PRE"
}

traza() { # cadena fase mmss coste modelo
  printf '{"type": "result", "session_id": "%s", "total_cost_usd": %s, "modelUsage": {"%s": {"inputTokens": 10, "outputTokens": 5, "costUSD": %s}}}\n' \
    "$1-$2-$3" "$4" "$5" "$4" > "$T/$1-$2-20261201T10$3.jsonl"
}

ev() { # cadena mmss evento...
  local n="$1" t="$2"; shift 2
  echo "2026-12-01T10:${t:0:2}:${t:2:2}+01:00 $*" >> "$C/$n.cadena"
}

# aprobada a la primera: maker 1.0 (barato) + rev 0.5
primera() { # cadena mm
  ev "$1" "${2}00" INICIO rama=x
  traza "$1" maker "${2}00" 1.0 barato
  traza "$1" rev1 "${2}10" 0.5 pesado
  ev "$1" "${2}20" APPROVE ronda 1
}

# HOLD, arreglo y APPROVE; modelo del arreglo configurable
escalada() { # cadena mm [modelo_fix] [coste_fix]
  ev "$1" "${2}00" INICIO rama=x
  traza "$1" maker "${2}00" 1.0 barato
  traza "$1" rev1 "${2}10" 0.5 pesado
  ev "$1" "${2}20" HOLD ronda 1
  traza "$1" fix1 "${2}30" "${4:-3.0}" "${3:-pesado}"
  traza "$1" rev2 "${2}40" 0.5 pesado
  ev "$1" "${2}50" APPROVE ronda 2
}

run_cas() { run env TZ=CET-1 python3 "$SCRIPT" --trazas "$T" --cadenas "$C" --prerregistro "$PRE" "$@"; }
pj() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }
celda() { echo "$output" | pj "[c for c in d['celdas'] if c['tipo']=='$1'][0]$2"; }

@test "SE-557 AC-5: probabilidad, coste barato, escalado y coste de la cascada con intervalo y n" {
  primera aud-a 01; primera aud-b 02; primera aud-c 03; escalada aud-d 04
  run_cas --formato json
  [ "$status" -eq 0 ]
  [ "$(celda auditoria "['n']")" = "4" ]
  [ "$(celda auditoria "['modelo']")" = "barato" ]
  [ "$(celda auditoria "['p']")" = "0.75" ]
  [ "$(celda auditoria "['a_usd']")" = "1.5" ]
  [ "$(celda auditoria "['b_usd']")" = "3.5" ]
  [ "$(celda auditoria "['coste_cascada_usd']")" = "2.375" ]
  [ "$(celda auditoria "['umbral'] == 1.5/3.5")" = "True" ]
  [ "$(celda auditoria "['intervalos']['p'][0] <= 0.75 <= [c for c in d['celdas']][0]['intervalos']['p'][1]")" = "True" ]
  [ "$(celda auditoria "['rondas']")" = "{'1': 3, '2': 1}" ]
  run_cas
  [ "$status" -eq 0 ]
  [[ "$output" == *"auditoria"*"n=4"* ]]
}

@test "SE-557 AC-5: cuando p supera a/b con margen se dice que supera el umbral" {
  local i; for i in 10 11 12 13 14 15 16 17 18; do primera "aud-$i" "$i"; done
  escalada aud-z 30 pesado 20.0
  run_cas --formato json
  [ "$(celda auditoria "['decision']")" = "supera el umbral" ]
}

@test "SE-557 AC-8: si siempre hubo que escalar no se recomienda la cascada" {
  escalada aud-a 01; escalada aud-b 02; escalada aud-c 03
  run_cas --formato json
  [ "$status" -eq 0 ]
  [ "$(celda auditoria "['p']")" = "0.0" ]
  [ "$(celda auditoria "['decision']")" = "no recomienda cascada" ]
  run_cas
  [[ "$output" != *"supera el umbral"* ]]
}

@test "SE-557 AC-9: n por debajo del mínimo prerregistrado es inconcluyente" {
  prerreg 20
  primera aud-a 01; primera aud-b 02; escalada aud-c 03
  run_cas --formato json
  [ "$(celda auditoria "['decision']")" = "inconcluyente" ]
  [[ "$(celda auditoria "['motivo']")" == *"mínimo prerregistrado 20"* ]]
}

@test "SE-557: sin escalados (b desconocido) es inconcluyente y no vale 0" {
  primera aud-a 01; primera aud-b 02; primera aud-c 03
  run_cas --formato json
  [ "$(celda auditoria "['b_usd']")" = "None" ]
  [ "$(celda auditoria "['coste_cascada_usd']")" = "None" ]
  [ "$(celda auditoria "['decision']")" = "inconcluyente" ]
}

@test "SE-557: un escalado con el mismo modelo que la autora no es cascada de modelos" {
  primera aud-a 01; primera aud-b 02; escalada aud-c 03 barato
  run_cas --formato json
  [ "$(celda auditoria "['decision']")" = "inconcluyente" ]
  [[ "$(celda auditoria "['motivo']")" == *"modelo distinto"* ]]
}

@test "SE-557: abiertas, sin veredicto, sin medir y posteriores a --hasta se cuentan aparte" {
  primera aud-a 01
  ev abierta 0500 INICIO rama=x; traza abierta maker 0500 9.0 barato; ev abierta 0520 HOLD ronda 1
  ev sinver 0600 INICIO rama=x; traza sinver maker 0600 9.0 barato; ev sinver 0620 TOPE_RONDAS x
  ev cuota 0700 INICIO rama=x; traza cuota rev1 0710 9.0 pesado; ev cuota 0720 APPROVE ronda 1
  echo '{"type": "result", "session_id": "q", "terminal_reason": "api_error", "total_cost_usd": 0}' > "$T/cuota-maker-20261201T100700.jsonl"
  primera tarde 50
  echo 'no json' >> "$T/aud-a-maker-20261201T100100.jsonl"
  traza huerfana maker 0900 9.0 barato
  run_cas --formato json --hasta 2026-12-01T10:30:00+01:00
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "[d['excluidas'][k] for k in ('abiertas','sin_veredicto','coste_sin_medir','posteriores_a_hasta')]")" = "[1, 1, 1, 1]" ]
  [ "$(echo "$output" | pj "d['huerfanas']")" = "1" ]
  [ "$(echo "$output" | pj "d['malformadas']")" = "1" ]
  [ "$(echo "$output" | pj "d['cohorte']['cadenas']")" = "1" ]
  [ "$(celda auditoria "['a_usd']")" = "1.5" ]
}

@test "SE-557: una cadena iniciada antes de la primera traza queda censurada" {
  primera aud-a 01
  echo '2026-11-01T10:00:00+01:00 INICIO rama=x' > "$C/vieja.cadena"
  ev vieja 0800 APPROVE ronda 2
  traza vieja rev2 0800 9.0 pesado
  run_cas --formato json
  [ "$(echo "$output" | pj "d['excluidas']['censuradas']")" = "1" ]
}

@test "SE-557 AC-4: el informe cita fecha y huella del prerregistro" {
  primera aud-a 01
  run_cas --formato json
  [ "$(echo "$output" | pj "d['prerregistro']['fecha']")" = "2026-01-01T00:00:00+01:00" ]
  [ "$(echo "$output" | pj "d['prerregistro']['sha256']")" = "$(sha256sum "$PRE" | cut -d' ' -f1)" ]
  run_cas
  [[ "$output" == *"coste teórico del cliente, no facturado"* ]]
  [[ "$output" == *"Prerregistro: 2026-01-01"* ]]
}

@test "SE-557 AC-4: sin prerregistro, incompleto o fechado en el futuro no hay resultado" {
  run python3 "$SCRIPT" --trazas "$T" --cadenas "$C"
  [ "$status" -ne 0 ]
  prerreg 3 2999-01-01T00:00:00+01:00
  run_cas
  [ "$status" -eq 2 ]
  [[ "$output" == *"csc-cascada: prerregistro"*"futuro"* ]]
  echo '{"fecha": "2026-01-01T00:00:00+01:00"}' > "$PRE"
  run_cas
  [ "$status" -eq 2 ]
  [[ "$output" == *"csc-cascada: prerregistro"* ]]
}

@test "SE-557 AC-12: el experimento no escribe ni toca enrutado; no hay rutas de instalación" {
  primera aud-a 01
  before="$(git status --porcelain | wc -l)"
  run_cas
  [ "$(git status --porcelain | wc -l)" = "$before" ]
  run grep -En "/home/|/Users/|open\(.*['\"][wa]|write_text|subprocess|os\.system" "$SCRIPT"
  [ "$status" -eq 1 ]
}
