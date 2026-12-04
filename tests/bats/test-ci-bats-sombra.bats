#!/usr/bin/env bats
# Piloto en sombra de «BATS Hook Tests»: repartidor de grupos (ci-bats-sombra-grupo.sh), comparador de flujos
# (ci-bats-sombra-compare.py) y aislamiento del workflow (bats-sombra.yml no toca checks obligatorios).
# Ref: .github/workflows/ci.yml, job bats-tests («BATS Hook Tests»), que el piloto replica sin sustituir.
# Los escenarios del comparador los genera tests/fixtures/bats-sombra-gen.py con las etapas reales de los dos
# workflows, así que un cambio de pasos en ci.yml o en bats-sombra.yml se refleja aquí sin tocar fixtures.

ROOT="$BATS_TEST_DIRNAME/../.."
SCRIPT="scripts/ci-bats-sombra-grupo.sh"
GRUPO="$ROOT/$SCRIPT"
CMP="$ROOT/scripts/ci-bats-sombra-compare.py"
GEN="$ROOT/tests/fixtures/bats-sombra-gen.py"
WF="$ROOT/.github/workflows/bats-sombra.yml"

setup() {
  TMP="$(mktemp -d)"
  REPO="$TMP/repo"
  mkdir -p "$REPO/tests/bats" "$REPO/tests/otra" "$REPO/scripts"
  cp "$GRUPO" "$REPO/scripts/"
  for s in a b c d e; do
    printf '#!/usr/bin/env bats\n@test "%s pasa" { true; }\n' "$s" > "$REPO/tests/bats/test-$s.bats"
  done
  printf '#!/usr/bin/env bats\n@test "roja" { false; }\n' > "$REPO/tests/bats/test-roja.bats"
  printf '#!/usr/bin/env bats\n@test "fuera de bats" { true; }\n' > "$REPO/tests/otra/test-z.bats"
  git -C "$REPO" init -q
}

teardown() {
  rm -rf "$TMP"
}

grupo() { (cd "$REPO" && bash scripts/ci-bats-sombra-grupo.sh "$@"); }

# Genera el escenario con las variantes dadas y ejecuta el comparador sobre él.
comparar() {
  python3 -I "$GEN" "$TMP/fx" "$ROOT" "$@"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$ROOT"
}

# ── Repartidor ──

@test "dinámico: cada suite cae en exactamente un grupo y la unión es la selección" {
  sel="test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats"
  todas=""
  for i in 0 1 2 3; do
    run grupo "$i" 4 "$sel"
    [ "$status" -eq 0 ]
    todas+="$(grep '^SOMBRA-SUITE' <<<"$output" | sed 's/^SOMBRA-SUITE tests\/bats\///') "
  done
  [ "$(tr ' ' '\n' <<<"$todas" | grep -v '^$' | sort | tr '\n' ' ')" = "test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats " ]
  [ "$(tr ' ' '\n' <<<"$todas" | grep -v '^$' | sort | uniq -d | wc -l)" -eq 0 ]
}

@test "dinámico: el reparto es por posición (i módulo N, función mine)" {
  run grupo 1 4 "test-a.bats test-b.bats test-c.bats test-d.bats test-e.bats"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SOMBRA-SUITE tests/bats/test-b.bats"* ]]
  [[ "$output" != *"test-a.bats"* ]]
  [[ "$output" != *"test-e.bats"* ]]
}

@test "plan: acredita el reparto de cada grupo, también el vacío (total 0), igual que lo ejecutan los grupos" {
  run grupo --plan 4 "test-a.bats test-b.bats test-c.bats"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SOMBRA-MODO dinamico"* ]]
  [[ "$output" == *"SOMBRA-PLAN b2 tests/bats/test-c.bats"* ]]
  [[ "$output" == *"SOMBRA-PLAN-TOTAL b3 0"* ]]
  plan_b1="$(grep '^SOMBRA-PLAN b1 ' <<<"$output" | cut -d' ' -f3)"
  run grupo 1 4 "test-a.bats test-b.bats test-c.bats"
  [ "$(grep '^SOMBRA-SUITE' <<<"$output" | cut -d' ' -f2)" = "$plan_b1" ]
  run grupo 3 4 "test-a.bats test-b.bats test-c.bats"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^SOMBRA-SUITE' <<<"$output")" -eq 0 ]
}

@test "fail-fast dinámico: para en la primera suite roja, como el paso original" {
  run grupo 0 1 "test-a.bats test-roja.bats test-b.bats"
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL: test-roja.bats"* ]]
  [[ "$output" != *"SOMBRA-SUITE tests/bats/test-b.bats"* ]]
}

@test "FULL: recorre todas las suites de tests/ como run-all.sh y falla al final" {
  run grupo 0 1 FULL
  [ "$status" -eq 1 ]
  [[ "$output" == *"SOMBRA-MODO FULL"* ]]
  [[ "$output" == *"SOMBRA-SUITE tests/otra/test-z.bats"* ]]
  [[ "$output" == *"FAIL tests/bats/test-roja.bats"* ]]
  [ "$(grep -c '^SOMBRA-SUITE' <<<"$output")" -eq 7 ]
}

@test "FULL: un grupo sin suites rojas termina en verde" {
  # Orden: bats/test-a..e, bats/test-roja, otra/test-z → grupo 0 de 2 = a, c, e, z.
  run grupo 0 2 FULL
  [ "$status" -eq 0 ]
  [ "$(grep -c '^SOMBRA-SUITE' <<<"$output")" -eq 4 ]
  [[ "$output" != *"test-roja"* ]]
}

@test "invalid/boundary: rechaza índice fuera de rango, enteros no válidos y selección empty" {
  run grupo 4 4 "test-a.bats"
  [ "$status" -eq 2 ]
  run grupo x 4 "test-a.bats"
  [ "$status" -eq 2 ]
  run grupo 0 4 "   "
  [ "$status" -eq 2 ]
  run grupo --plan 0 "test-a.bats"
  [ "$status" -eq 2 ]
}

@test "invalid: rechaza (reject) nombres de suite con recorrido de ruta o metacaracteres" {
  run grupo 0 1 "../../etc/passwd.bats"
  [ "$status" -eq 2 ]
  run grupo 0 1 'test-a.bats;touch'
  [ "$status" -eq 2 ]
}

# ── Comparador ──

@test "comparador: nueve jobs, etapas completas, plan cumplido y mismas pruebas → equivalencia, rc 0" {
  comparar
  [ "$status" -eq 0 ]
  [[ "$output" == *"| jobs | 1 | 9 de 9 |"* ]]
  [[ "$output" == *"**Veredicto coincide:** sí"* ]]
  [[ "$output" == *"Sin incidencias"* ]]
  [[ "$output" == *"| b3 | éxito |"* ]]
  [[ "$output" == *"| tiempo de pared (min) | 20.0 | 8.7 |"* ]]
  [[ "$output" == *"**Equivalencia:** sí"* ]]
}

@test "missing: job de la sombra ausente → ausente, NO VERIFICADO, sin minutos ni pared parciales" {
  comparar sin-b2
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | éxito | ausente (b2) |"* ]]
  [[ "$output" == *"| jobs | 1 | 8 de 9 |"* ]]
  [[ "$output" == *"| tiempo de pared (min) | 20.0 | NO VERIFICADO |"* ]]
  [[ "$output" == *"**Equivalencia:** NO VERIFICADA"* ]]
}

@test "missing: job actual ausente → ausente y no comparable" {
  comparar actual-ausente
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | ausente | éxito |"* ]]
}

@test "skip: un job omitido no cuenta como éxito" {
  comparar b3-omitido
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | éxito | omitido (b3) |"* ]]
  [[ "$output" == *"| b3 | omitido |"* ]]
}

@test "missing: log presente sin resultados reconocibles en el job actual → NO VERIFICADO" {
  comparar actual-sin-resultados
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: actual: log presente pero sin resultados de pruebas reconocibles"* ]]
}

@test "missing: suite de un grupo sin resultados reconocibles → NO VERIFICADO aunque el job sea verde" {
  comparar b1-sin-resultados
  [ "$status" -eq 3 ]
  [[ "$output" == *"| b1 | éxito |"* ]]
  [[ "$output" == *"NO VERIFICADO: b1: suite tests/bats/test-b.bats sin resultados reconocibles (anunciadas —, vistas 0)"* ]]
}

@test "empty: grupo vacío sin reparto acreditado por el plan → NO VERIFICADO" {
  comparar b3-vacio-sin-plan
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: selección: el plan no acredita el reparto de b3"* ]]
}

@test "empty: grupo vacío al que el plan asignó suites → NO VERIFICADO" {
  comparar b1-vacio-con-suites
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: b1: ejecutó 0 suites y el plan le asignó 1"* ]]
}

@test "missing: etapa prevista ausente en un job verde → NO VERIFICADO" {
  comparar etapa-ausente-fijos
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: fijos-b: etapa «Dome guard parity (SE-436 S5)» ausente"* ]]
}

@test "missing: log de un grupo no disponible → NO VERIFICADO" {
  comparar b0-log-ausente
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: b0: log no disponible"* ]]
}

@test "veredicto: cancelación no es comparable; timeout cuenta como fallo y da diferencia verificada" {
  comparar b1-cancelado
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | éxito | cancelación |"* ]]
  comparar b1-timeout
  [ "$status" -eq 1 ]
  [[ "$output" == *"| veredicto | éxito | fallo |"* ]]
  [[ "$output" == *"**Veredicto coincide:** NO"* ]]
}

@test "fail en ambos flujos con la misma prueba roja → equivalentes" {
  comparar actual-fallo b1-fallo
  [ "$status" -eq 0 ]
  [[ "$output" == *"| veredicto | fallo | fallo |"* ]]
  [[ "$output" == *"| fail | 1 | 1 |"* ]]
}

@test "una prueba que solo corre en la sombra sale como diferencia y rc 1" {
  python3 -I "$GEN" "$TMP/fx" "$ROOT"
  printf '%s\n' '2026-12-03T07:01:00.0000000Z ok 9 prueba extra' >> "$TMP/fx/log-21.txt"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"### Solo en la sombra (1)"* ]]
  [[ "$output" == *"bats: prueba extra → ok"* ]]
}

@test "missing: job actual en curso → NO VERIFICADO (en curso)" {
  comparar actual-en-curso
  [ "$status" -eq 3 ]
  [[ "$output" == *"| veredicto | NO VERIFICADO (en curso) | éxito |"* ]]
}

@test "invalid: una condición if que el comparador no sabe interpretar → NO VERIFICADO" {
  mkdir -p "$TMP/raiz/.github/workflows"
  cp "$ROOT/.github/workflows/ci.yml" "$TMP/raiz/.github/workflows/"
  sed "s/if: matrix.grupo == 'post'/if: github.actor == 'x'/" "$WF" > "$TMP/raiz/.github/workflows/bats-sombra.yml"
  python3 -I "$GEN" "$TMP/fx" "$ROOT"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$TMP/raiz"
  [ "$status" -eq 3 ]
  [[ "$output" == *"condición no interpretable en bats-sombra.yml"* ]]
}

@test "nonexistent/invalid: ignora runs de otro SHA y rechaza un SHA mal formado" {
  python3 -I "$GEN" "$TMP/fx" "$ROOT"
  run python3 "$CMP" fff0000 --fixture "$TMP/fx" --raiz "$ROOT"
  [ "$status" -eq 3 ]
  [[ "$output" == *"run/3"* ]]
  [[ "$output" == *"Run sombra (bats-sombra.yml): NO VERIFICADO"* ]]
  run python3 "$CMP" 'abc;rm' --fixture "$TMP/fx"
  [ "$status" -eq 2 ]
}

# ── Workflow ──

@test "los guiones del piloto son estrictos (set -uo pipefail)" {
  grep -qE '^set -uo pipefail$' "$GRUPO"
  head -1 "$GRUPO" | grep -q '^#!/usr/bin/env bash$'
}

@test "workflow en sombra: sin merge_group, sin permisos de escritura y sin el nombre del check obligatorio" {
  run grep -E '^\s+merge_group:' "$WF"
  [ "$status" -eq 1 ]
  run grep -E 'write' "$WF"
  [ "$status" -eq 1 ]
  run grep -E 'name: BATS Hook Tests$' "$WF"
  [ "$status" -eq 1 ]
  grep -qE '^  contents: read$' "$WF"
}

@test "workflow en sombra: copia la selección de ci.yml y deja el reparto en el log del plan" {
  grep -q 'SAVIA_BATS_FULL_THRESHOLD_PCT: 50' "$ROOT/.github/workflows/ci.yml"
  grep -q 'SAVIA_BATS_FULL_THRESHOLD_PCT: 50' "$WF"
  grep -q 'bash scripts/ci-select-bats.sh --base "$SELECT_BASE"' "$WF"
  grep -q 'grupo: \[fijos-a, fijos-b, post, b0, b1, b2, b3\]' "$WF"
  grep -q 'ci-bats-sombra-grupo.sh" --plan' "$WF"
}

@test "workflow en sombra: el autotest es un job aparte, fuera del prefijo de los jobs comparados" {
  grep -q 'name: Piloto sombra / autotest' "$WF"
  grep -q 'run: bats tests/bats/test-ci-bats-sombra.bats' "$WF"
  run grep -E 'name: BATS sombra / autotest' "$WF"
  [ "$status" -eq 1 ]
}

@test "workflow en sombra: sha y base opcionales; los guiones del piloto salen de fuera del árbol" {
  grep -q 'sha:' "$WF"
  grep -q 'base:' "$WF"
  grep -q 'ref: ${{ inputs.sha }}' "$WF"
  grep -q 'SELECT_BASE: ${{ inputs.base || ' "$WF"
  grep -q 'RUNNER_TEMP/piloto/ci-bats-sombra-grupo.sh' "$WF"
  run grep -E 'run: bash scripts/ci-bats-sombra-grupo.sh' "$WF"
  [ "$status" -eq 1 ]
}

@test "comparador: el autotest no cuenta entre los 9 jobs ni en sus minutos; se informa aparte y suma al coste" {
  comparar
  [ "$status" -eq 0 ]
  [[ "$output" == *"| jobs | 1 | 9 de 9 |"* ]]
  [[ "$output" == *"| autotest (éxito) | 2.2 | 3 |"* ]]
  [[ "$output" == *"| coste total del piloto = 9 jobs comparados + autotest | "* ]]
  [[ "$output" == *"Job autotest: https://example.invalid/job/28"* ]]
  [[ "$output" != *"| Piloto sombra / autotest |"* ]]
}

@test "missing: sin job de autotest el coste total del piloto es NO VERIFICADO, no cero" {
  comparar sin-autotest
  [ "$status" -eq 0 ]
  [[ "$output" == *"| coste total del piloto = 9 jobs comparados + autotest | NO VERIFICADO | NO VERIFICADO |"* ]]
}

@test "caso rojo: la CI para en la primera suite roja y la sombra sigue → mismo veredicto, distinto conjunto, rc 1" {
  comparar ci-corta-en-b b1-fallo
  [ "$status" -eq 1 ]
  [[ "$output" == *"| veredicto | fallo | fallo |"* ]]
  [[ "$output" == *"**Veredicto coincide:** sí"* ]]
  [[ "$output" == *"**Mismo conjunto de pruebas y resultados:** NO"* ]]
  [[ "$output" == *"### Solo en la sombra"* ]]
  [[ "$output" == *"bats: c uno → ok"* ]]
  [[ "$output" == *"**Equivalencia:** NO"* ]]
}

@test "runs sin head_sha común: por id, con el mismo SHA probado en los dos logs → comparables" {
  python3 -I "$GEN" "$TMP/fx" "$ROOT" cruzado
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$ROOT" --run-ci 1 --run-sombra 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"mismo SHA probado: sí"* ]]
}

@test "runs sin head_sha común: SHA probado distinto o no acreditado → NO VERIFICADO" {
  python3 -I "$GEN" "$TMP/fx" "$ROOT" cruzado-distinto
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$ROOT" --run-ci 1 --run-sombra 2
  [ "$status" -eq 3 ]
  [[ "$output" == *"los dos flujos probaron SHA distintos"* ]]
  python3 -I "$GEN" "$TMP/fx" "$ROOT"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$ROOT" --run-ci 1 --run-sombra 2
  [ "$status" -eq 3 ]
  [[ "$output" == *"no se puede acreditar el SHA probado"* ]]
}

@test "un despacho manual con el mismo head_sha no sustituye al run de pull_request de la sombra" {
  comparar
  [ "$status" -eq 0 ]
  [[ "$output" == *"/run/2"* ]]
  [[ "$output" != *"/run/9"* ]]
}

@test "invalid: un átomo desconocido dentro de una condición con || o && también es NO VERIFICADO" {
  mkdir -p "$TMP/raiz/.github/workflows"
  cp "$ROOT/.github/workflows/ci.yml" "$TMP/raiz/.github/workflows/"
  sed "s/if: matrix.grupo == 'post'/if: matrix.grupo == 'post' || github.actor == 'x'/" "$WF" > "$TMP/raiz/.github/workflows/bats-sombra.yml"
  python3 -I "$GEN" "$TMP/fx" "$ROOT"
  run python3 "$CMP" abc1234 --fixture "$TMP/fx" --raiz "$TMP/raiz"
  [ "$status" -eq 3 ]
  [[ "$output" == *"condición no interpretable en bats-sombra.yml"* ]]
}

@test "los pasos de fijos-a y fijos-b son disjuntos y juntos cubren los pasos fijos de ci.yml" {
  run python3 -I - "$ROOT" <<'PY'
import importlib.util, sys
from pathlib import Path
r = Path(sys.argv[1])
spec = importlib.util.spec_from_file_location("cmp", r / "scripts/ci-bats-sombra-compare.py")
c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
wf = (r / ".github/workflows/bats-sombra.yml").read_text()
a, _ = c.esperados_sombra(wf, "fijos-a"); b, _ = c.esperados_sombra(wf, "fijos-b")
comunes = {"Checkout", "Guiones del piloto fuera del árbol", "Setup Node.js", "Install BATS and dependencies",
           "Generate derived artifacts (SE-501)", "Set up Bun (dual-cli parity)"}
pa, pb = [x for x in a if x not in comunes], [x for x in b if x not in comunes]
assert pa and pb and not set(pa) & set(pb), (pa, pb)
ci, _ = c.esperados_ci((r / ".github/workflows/ci.yml").read_text(), "dinamico")
orden = [x for x in ci if x in set(pa) | set(pb)]
assert sorted(orden) == sorted(pa + pb) and [x for x in orden if x in pa] == pa and [x for x in orden if x in pb] == pb
PY
  [ "$status" -eq 0 ]
}

@test "docs del piloto: citan el comparador real (.py) y el recuento de jobs y grupos vigente" {
  [ -f "$CMP" ]
  run grep -q "ci-bats-sombra-compare\.sh" "$WF"
  [ "$status" -eq 1 ]
  grep -q "ci-bats-sombra-compare\.py" "$WF"
  run grep -q "entre los ocho jobs" "$WF"
  [ "$status" -eq 1 ]
  grep -q "entre los nueve jobs" "$WF"
  run grep -q "6 grupos paralelos" "$ROOT/CHANGELOG.d/ci-bats-sombra-piloto.md"
  [ "$status" -eq 1 ]
  grep -q "7 grupos paralelos" "$ROOT/CHANGELOG.d/ci-bats-sombra-piloto.md"
}

# Estricto: verde solo con todos los grupos de la matriz vigente, sin jobs de más ni de menos.
# Cada caso muta la matriz de la raíz; el run del fixture sale del workflow real y lleva todos los jobs.
matriz() {
  local d="$TMP/m$RANDOM"
  mkdir -p "$d/raiz/.github/workflows"
  cp "$ROOT/.github/workflows/ci.yml" "$d/raiz/.github/workflows/"
  sed "s/grupo: \[fijos-a, fijos-b, post, b0, b1, b2, b3\]/grupo: [$1]/" "$WF" > "$d/raiz/.github/workflows/bats-sombra.yml"
  python3 -I "$GEN" "$d/fx" "$ROOT"
  run python3 "$CMP" abc1234 --fixture "$d/fx" --raiz "$d/raiz"
}

@test "estricto: una matriz sin grupos no puede dar verde" {
  matriz ""
  [ "$status" -eq 3 ]
  [[ "$output" == *"NO VERIFICADO: la matriz de bats-sombra.yml"* ]]
}

@test "estricto: una matriz sin grupos de selección (bN) o sin fijos no puede dar verde" {
  matriz "fijos-a, fijos-b, post"
  [ "$status" -eq 3 ]
  [[ "$output" == *"sin grupos de selección"* ]]
  matriz "post, b0, b1, b2, b3"
  [ "$status" -eq 3 ]
  [[ "$output" == *"sin grupos fijos"* ]]
}

@test "estricto: un job del run que la matriz vigente no prevé no puede dar verde" {
  matriz "fijos-a, fijos-b, b0, b1, b2, b3"
  [ "$status" -eq 3 ]
  [[ "$output" == *"job inesperado en el run de la sombra: BATS sombra / post"* ]]
}

# Cobertura: una matriz recortada con un run coherente con ella (la PR que recorta el piloto) tampoco da verde.
matriz_coherente() {
  local d="$TMP/c$RANDOM"
  mkdir -p "$d/raiz/.github/workflows" "$d/raiz/scripts"
  cp "$ROOT/.github/workflows/ci.yml" "$d/raiz/.github/workflows/"
  cp "$CMP" "$d/raiz/scripts/"
  sed "s/grupo: \[fijos-a, fijos-b, post, b0, b1, b2, b3\]/grupo: [$1]/" "$WF" > "$d/raiz/.github/workflows/bats-sombra.yml"
  python3 -I "$GEN" "$d/fx" "$d/raiz"
  run python3 "$CMP" abc1234 --fixture "$d/fx" --raiz "$d/raiz"
}

@test "cobertura: una matriz sin post, con el run generado desde ella, no da equivalencia" {
  matriz_coherente "fijos-a, fijos-b, b0, b1, b2, b3"
  [ "$status" -eq 3 ]
  [[ "$output" == *"etapa de ci.yml sin cubrir en la sombra: Run test quality audit"* ]]
  [[ "$output" != *"Equivalencia:** sí"* ]]
}

@test "cobertura: una matriz sin fijos-b, con el run generado desde ella, no da equivalencia" {
  matriz_coherente "fijos-a, post, b0, b1, b2, b3"
  [ "$status" -eq 3 ]
  [[ "$output" == *"etapa de ci.yml sin cubrir en la sombra: Dome guard parity (SE-436 S5)"* ]]
}

@test "cobertura: el reparto vigente completo sigue dando equivalencia (las subidas y la ejecución dinámica son sustituciones de diseño)" {
  matriz_coherente "fijos-a, fijos-b, post, b0, b1, b2, b3"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Sin incidencias"* ]]
}

@test "honestidad: con jobs ausentes la sección de evidencia no dice «Sin incidencias»" {
  comparar sin-b2
  [[ "$output" != *"Sin incidencias"* ]]
}

@test "invalid: sin --fixture un SHA corto se rechaza (la API solo casa con el SHA completo)" {
  run python3 "$CMP" 4f36f7e1aeda --raiz "$ROOT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"40"* ]]
}

@test "seguridad: todo checkout del workflow sombra desactiva persist-credentials (el código de la PR no ve el token)" {
  wf="$BATS_TEST_DIRNAME/../../.github/workflows/bats-sombra.yml"
  n_checkout=$(grep -c 'uses: actions/checkout@' "$wf")
  n_off=$(grep -cE '^\s+persist-credentials: false\s*$' "$wf" || true)
  [ "$n_checkout" -gt 0 ]
  [ "$n_off" -eq "$n_checkout" ]
}
