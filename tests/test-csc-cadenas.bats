#!/usr/bin/env bats
# tests/test-csc-cadenas.bats — ECDE A1: coste por contrato satisfecho (CSC) de las cadenas.
# Ref: scripts/csc-cadenas.py. Fixtures sintéticas en tests/fixtures/csc/<caso>/{trazas,cadenas}.
# Safety: solo lectura; el script nunca escribe en el repo.

SCRIPT="scripts/csc-cadenas.py"
FX="tests/fixtures/csc"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  # Las marcas de los nombres de traza son hora local (sin zona) y los libros de cadena llevan
  # +01:00: las fixtures están escritas para Europe/Madrid. En un runner UTC la cadena «nuevo»
  # caía antes del corte y --desde excluía 2 en vez de 1 (nocturna de 2026-12-04).
  export TZ=Europe/Madrid
}

# jq-less: extrae una expresión Python de la salida JSON (stdin).
pj() { python3 -c "import sys,json; d=json.load(sys.stdin); print($1)"; }

run_csc() { # caso [args...]
  local caso="$1"; shift
  # Las fixtures llevan +01:00 en los libros y marcas ingenuas en los nombres de traza (hora
  # local): sin fijar la zona el resultado dependía de la del equipo (en CI, UTC, fallaba).
  run env TZ=CET-1 python3 "$SCRIPT" --trazas "$FX/$caso/trazas" --cadenas "$FX/$caso/cadenas" "$@"
}

# ── Positivos ───────────────────────────────────────────────────────

@test "P1: dos cadenas APPROVE y traza con dos resultados: coste y CSC exactos" {
  run_csc p1 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "4.0" ]
  [ "$(echo "$output" | pj "d['cohorte']['satisfechas']")" = "2" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['csc_usd'],6)")" = "2.0" ]
}

@test "P2: HOLD, arreglo y APPROVE: se imputan las tres fases (cadena con guiones)" {
  run_csc p2 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "2.0" ]
  [ "$(echo "$output" | pj "round(d['por_fase']['maker'],6)")" = "1.0" ]
  [ "$(echo "$output" | pj "round(d['por_fase']['revisoras'],6)")" = "0.75" ]
  [ "$(echo "$output" | pj "round(d['por_fase']['arreglos'],6)")" = "0.25" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['csc_usd'],6)")" = "2.0" ]
}

@test "P3: la cadena sin APPROVE (TOPE_RONDAS) entra en el numerador" {
  run_csc p3 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['cohorte']['cadenas']")" = "2" ]
  [ "$(echo "$output" | pj "d['cohorte']['satisfechas']")" = "1" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "4.0" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['csc_usd'],6)")" = "4.0" ]
}

# ── Negativos ───────────────────────────────────────────────────────

@test "N1: sin ninguna APPROVE: 'CSC: indefinido', salida 0, con coste y tasa" {
  run_csc n1
  [ "$status" -eq 0 ]
  [[ "$output" == *"CSC: indefinido"* ]]
  [[ "$output" == *"2.00"* ]]
  [[ "$output" == *"tasa"* ]]
  run_csc n1 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['cohorte']['csc_usd']")" = "None" ]
}

@test "N2: línea JSON malformada: se cuenta y el resto se suma" {
  run_csc n2 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['malformadas']")" = "1" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "1.5" ]
}

@test "N3: total_cost_usd distinto de la suma de modelUsage: advertencia explícita" {
  run_csc n3 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "len(d['advertencias'])")" = "1" ]
  run_csc n3
  [[ "$output" == *"ADVERTENCIA"* ]]
}

@test "N4: traza sin cadena conocida: huérfana, no se suma" {
  run_csc n4 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "len(d['huerfanas'])")" = "1" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "1.0" ]
  run_csc n4
  [[ "$output" == *"huérfana"* ]]
}

@test "N5: directorio inexistente: error, código distinto de 0" {
  run python3 "$SCRIPT" --trazas "$FX/no-existe" --cadenas "$FX/p1/cadenas"
  [ "$status" -ne 0 ]
  run python3 "$SCRIPT" --trazas "$FX/p1/trazas" --cadenas "$FX/no-existe"
  [ "$status" -ne 0 ]
}

@test "--trazas y --cadenas son obligatorios" {
  run python3 "$SCRIPT"
  [ "$status" -ne 0 ]
}

# ── AC4-AC8 ─────────────────────────────────────────────────────────

@test "AC4: cadena abierta se lista aparte y no entra en el denominador" {
  run_csc mix --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "[a['cadena'] for a in d['abiertas']]")" = "['abierto']" ]
  [ "$(echo "$output" | pj "d['cohorte']['cadenas']")" = "2" ]
}

@test "AC5: api_error cuenta como intento rechazado con coste 'no medido' (null)" {
  run_csc mix --formato json
  [ "$(echo "$output" | pj "d['rechazados_por_limite']['intentos']")" = "1" ]
  [ "$(echo "$output" | pj "d['rechazados_por_limite']['coste_usd']")" = "None" ]
  run_csc mix
  [[ "$output" == *"no medido"* ]]
}

@test "AC6: --desde excluye cadenas anteriores a la primera traza e informa cuántas" {
  run_csc mix --formato json
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "7.0" ]
  run_csc mix --desde --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['excluidas_censura_izquierda']")" = "1" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "2.0" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['csc_usd'],6)")" = "2.0" ]
}

@test "AC7: proporción de caché leída y reparto por modelo y fase" {
  run_csc mix --desde --formato json
  [ "$(echo "$output" | pj "round(d['cache_leida'],2)")" = "0.88" ]
  [ "$(echo "$output" | pj "round(d['por_modelo']['claude-sonnet-5-5'],6)")" = "0.5" ]
  [ "$(echo "$output" | pj "round(d['por_modelo']['claude-opus-5-5'],6)")" = "1.5" ]
  [ "$(echo "$output" | pj "round(d['por_fase']['arreglos'],6)")" = "0.5" ]
}

@test "AC8: la cabecera declara coste estimado y criterio de satisfacción" {
  run_csc p1
  [[ "$output" == *"coste estimado por el CLI, no facturado"* ]]
  [[ "$output" == *"satisfacción = APPROVE de la revisora"* ]]
}

@test "el script no escribe en el repo" {
  before="$(git status --porcelain | wc -l)"
  run_csc mix --desde
  after="$(git status --porcelain | wc -l)"
  [ "$before" = "$after" ]
}

# ── Revisión r0: P1-1 (coste acumulado por session_id) ──────────────

@test "R-P1-1: dos result de la misma session_id (acumulado) cuentan el último, sesiones distintas suman" {
  run_csc s1 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "2.0" ]
  [ "$(echo "$output" | pj "round(d['por_modelo']['claude-opus-5-5'],6)")" = "2.0" ]
  [ "$(echo "$output" | pj "d['advertencias']")" = "[]" ]
}

@test "R-P1-2: api_error con coste >0 es rechazado, no coste útil; su coste va aparte" {
  run_csc s2 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['rechazados_por_limite']['intentos']")" = "1" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "1.0" ]
  [ "$(echo "$output" | pj "round(d['rechazados_por_limite']['coste_antes_corte_usd'],6)")" = "0.7" ]
  run_csc s2
  [[ "$output" == *"antes del corte"* ]]
}

@test "R-P2-1: marca que encaja con la regex pero no es fecha: huérfana, sin traceback" {
  run_csc s3 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "[h['fichero'] for h in d['huerfanas']]")" = "['c-maker-20261399T999999.jsonl']" ]
  [ "$(echo "$output" | pj "round(d['cohorte']['coste_usd'],6)")" = "1.0" ]
}

@test "R-P2-2: con --desde, cadena sin INICIO legible se cuenta aparte" {
  run_csc s4 --desde 2026-12-01T00:00:00+01:00 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['sin_inicio_con_desde']")" = "1" ]
  run_csc s4 --desde 2026-12-01T00:00:00+01:00
  [[ "$output" == *"sin INICIO legible"* ]]
}

@test "R-P2-3: INICIO en UTC se convierte a la zona de las marcas locales" {
  TZ=Europe/Madrid run_csc s5 --desde --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['excluidas_censura_izquierda']")" = "0" ]
  [ "$(echo "$output" | pj "d['cohorte']['cadenas']")" = "2" ]
}

@test "R-P2-4: total_cost_usd>0 sin modelUsage: advertencia" {
  run_csc s6 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "len(d['advertencias'])")" = "1" ]
}

@test "R-P2-5: rechazados de la cohorte separados del total global" {
  run_csc s7 --formato json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | pj "d['rechazados_por_limite']['intentos']")" = "2" ]
  [ "$(echo "$output" | pj "d['rechazados_por_limite']['intentos_cohorte']")" = "1" ]
  run_csc s7
  [[ "$output" == *"cohorte"*"global"* ]]
}
