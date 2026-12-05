#!/usr/bin/env bats
# Contenido mínimo de las specs SE-550..SE-555 mientras estén en PROPOSED:
# merge_group, recibos de merge-sprint, cifras medidas y limites declarados.
# Fija el fondo con comprobaciones por sección; se retira o actualiza al pasar a APPROVED.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  P="$REPO_ROOT/docs/propuestas"
  S550="$P/SE-550-bats-hook-tests-en-grupos-paralelos.md"
  S551="$P/SE-551-selector-de-suites-e-inventario-de-suites-fuera-de-la-ci-de-pr.md"
  S552="$P/SE-552-recibos-de-merge-sprint-fieles-al-veredicto-independiente.md"
}

# --- P1-1 SE-550: merge_group ---

@test "T1 de SE-550 incluye el disparador merge_group" {
  run bash -c "sed -n '/^### Transición/,/^### Reversión/p' '$S550' | grep -c 'merge_group'"
  [ "$output" -ge 1 ]
}

@test "SE-550 ya no deja merge_group fuera de alcance" {
  run grep -F 'Tocar `merge_group` o la cola de fusión' "$S550"
  [ "$status" -ne 0 ]
}

@test "SE-550 tiene un AC negativo sobre commit de grupo de la cola" {
  run bash -c "sed -n '/^Casos negativos/,/^## Slice/p' '$S550' | grep -ci 'commit de grupo'"
  [ "$output" -ge 1 ]
}

# --- P1-2 SE-552: SHA revisado vs fusionado ---

@test "SE-552 lista el campo digest del MERGED" {
  run bash -c "sed -n '/^## Problema/,/^## Lo que he entendido/p' '$S552' | grep -c 'digest'"
  [ "$output" -ge 1 ]
}

@test "SE-552 define el SHA revisado desde el manifiesto ligado por digest" {
  run bash -c "sed -n '/^### V\\./,/^### Propuestas/p' '$S552' | grep -i 'manifiesto' | grep -c 'digest'"
  [ "$output" -ge 1 ]
}

@test "SE-552 declara NO VERIFICADO cuando falta el manifiesto" {
  run bash -c "grep -i 'manifiesto' '$S552' | grep -c 'NO VERIFICADO'"
  [ "$output" -ge 1 ]
}

@test "la escena 4 de SE-552 no afirma que el recibo conserva los dos SHA" {
  run grep -F 'El recibo conserva los dos SHA' "$S552"
  [ "$status" -ne 0 ]
}

# --- P2-1 SE-552: límite de V1 junto a V1 ---

@test "el límite de V1 está junto a V1" {
  run bash -c "grep -A2 '^- \\*\\*V1\\.' '$S552' | grep -ci 'misma carpeta\\|mismo directorio'"
  [ "$output" -ge 1 ]
}

# --- P2-2 SE-552: tipos de pr ---

@test "SE-552 fija el tipo de pr entre registro y ledger" {
  run bash -c "grep -i 'pr' '$S552' | grep -i 'entero' | grep -ci 'cadena'"
  [ "$output" -ge 1 ]
}

# --- P2-3 y P2-4 SE-551 ---

@test "SE-551 no dice que alguien regenera .deps.json" {
  run grep -F 'hasta que alguien regenere' "$S551"
  [ "$status" -ne 0 ]
}

@test "SE-551 cita el generador de la CI" {
  run grep -F 'ci-bats-deps.sh --generate' "$S551"
  [ "$status" -eq 0 ]
}

@test "SE-551 usa el recuento medido de 150 ficheros" {
  run grep -F '(156 ficheros)' "$S551"
  [ "$status" -ne 0 ]
  run grep -F '(150 ficheros)' "$S551"
  [ "$status" -eq 0 ]
}

@test "SE-551 invoca el inventario con python3" {
  run grep -F 'bash scripts/suites-inventory.py' "$S551"
  [ "$status" -ne 0 ]
  run grep -F 'python3 scripts/suites-inventory.py --check' "$S551"
  [ "$status" -eq 0 ]
}

# --- P2-5 SE-550 ---

@test "SE-550 no llama suites a las pruebas" {
  run grep -F '1500 suites' "$S550"
  [ "$status" -ne 0 ]
}

@test "SE-550 cuenta 4 mediciones equivalentes" {
  run grep -F 'sí, en 3 mediciones' "$S550"
  [ "$status" -ne 0 ]
  run grep -F 'sí, en 4 mediciones' "$S550"
  [ "$status" -eq 0 ]
}

@test "SE-550 declara el coste como cota inferior" {
  run bash -c "grep -i 'cota inferior' '$S550' | wc -l"
  [ "$output" -ge 1 ]
}

# --- P2-6 etiqueta de encargo interno ---

@test "ninguna spec SE-550..555 lleva la etiqueta del encargo interno" {
  run bash -c "grep -l 'encargo integra-' '$P'/SE-55[0-5]-*.md"
  [ "$status" -ne 0 ]
}

# --- SE-552: el manifiesto no sobrevive a un nuevo plan ---

@test "SE-552 dice que el manifiesto se sobrescribe en cada plan" {
  run bash -c "grep -i 'sobrescribe' '$S552' | grep -ci 'plan'"
  [ "$output" -ge 1 ]
}

@test "SE-552 ya no presenta la falta de manifiesto como excepcion" {
  run grep -F 'Si falta el manifiesto, lo declara NO VERIFICADO' "$S552"
  [ "$status" -ne 0 ]
}

@test "SE-552 Pregunta 5 ofrece tres opciones (A, B, C)" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -cE '^   - [ABC]\\. '"
  [ "$output" -eq 3 ]
}

@test "SE-552 Pregunta 5 no recomienda recuperar el SHA por digest" {
  run grep -F 'lo recupera del manifiesto por `digest`' "$S552"
  [ "$status" -ne 0 ]
}

@test "SE-552 Pregunta 5 nombra reviews.jsonl, archivar por digest y sprints futuros" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' > \"\$BATS_TEST_TMPDIR/q5\"; grep -c 'reviews.jsonl' \"\$BATS_TEST_TMPDIR/q5\"; grep -ci 'archivar' \"\$BATS_TEST_TMPDIR/q5\"; grep -ci 'sprints futuros' \"\$BATS_TEST_TMPDIR/q5\""
  [ "${lines[0]}" -ge 1 ]
  [ "${lines[1]}" -ge 1 ]
  [ "${lines[2]}" -ge 1 ]
}

@test "SE-552 tiene un AC negativo con dos plan sucesivos" {
  run bash -c "sed -n '/^Casos negativos/,/^## Slice/p' '$S552' | grep -ci 'dos .plan.'"
  [ "$output" -ge 1 ]
}

@test "SE-552 AC-12 distingue NO VERIFICADO de OK en el periodo" {
  run bash -c "grep -A2 '^- \\*\\*AC-12' '$S552' | grep -c 'NO VERIFICADO'"
  [ "$output" -ge 1 ]
}

@test "SE-552 V5 declara que la ascendencia es mas estricta que la equivalencia de arbol" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -ci 'm.s estricto'"
  [ "$output" -ge 1 ]
}

# --- SE-552: una sola regla para elegir el SHA revisado ---

@test "SE-552 V5, AC-13 y opcion A comparten la regla de plan cortada en el ts del GRANT" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'GRANT'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -c 'GRANT'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'GRANT'"
  [ "$output" -ge 1 ]
}

@test "SE-552 la opcion A no dice que no se puede saber que revision autorizo la fusion" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'no se puede saber'"
  [ "$output" -eq 0 ]
}

@test "SE-552 la opcion A no elige la entrada mas reciente a secas" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'APPROVE m.s reciente'"
  [ "$output" -eq 0 ]
}

@test "SE-552 V5 marca ambiguo con mas de una candidata porque el manifiesto no guarda la hora del plan" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'm.s de una candidata'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'no guarda la hora del .plan'"
  [ "$output" -ge 1 ]
}

@test "SE-552 V5 no reconstruye eligiendo la revision mas reciente entre varias" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'la revisi.n m.s reciente que pasa'"
  [ "$output" -eq 0 ]
}

@test "SE-552 AC-13 da NO VERIFICADO ambiguo a revisada, rebasada y re-revisada" {
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -ci 're-revisada'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -c 'sale .reconstruido. con el SHA que habr'"
  [ "$output" -eq 0 ]
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -c 'NO VERIFICADO: ambiguo'"
  [ "$output" -ge 1 ]
}

@test "SE-552 la opcion A solo reconstruye con una candidata y B es la que cierra la ambiguedad" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'una sola candidata'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'solo es ambigua de verdad si'"
  [ "$output" -eq 0 ]
}

# --- SE-552: candidatas sin filtrar por ascendencia (revision r1, P1-1) ---

@test "SE-552 V5 cuenta como candidatas todas las revisiones validas sin filtrar por ascendencia" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'sin filtrar por ascendencia'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'y que son ascendientes de .head. o la igualan'"
  [ "$output" -eq 0 ]
}

@test "SE-552 V5 solo reconstruye con una candidata que es ascendiente o igual; una sola no ascendiente es DISCREPANTE" {
  run bash -c "grep -A1 '^- \\*\\*V5' '$S552' | grep -c 'una sola candidata que no es ascendiente'"
  [ "$output" -ge 1 ]
}

@test "SE-552 AC-13 incluye el caso negativo de revision no ascendiente mas re-revision entre plan y GRANT" {
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -c 'no ascendiente'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*AC-13' '$S552' | grep -c 'entre el .plan. y el GRANT'"
  [ "$output" -ge 1 ]
}

@test "SE-552 la opcion A dice que es mas estricta que la regla de plan, no que es la regla de plan" {
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'con la regla de .plan.'"
  [ "$output" -eq 0 ]
  run bash -c "sed -n '/^5\\. \\*\\*/,/^## Dependencias/p' '$S552' | grep -E '^   - A\\. ' | grep -c 'm.s estricta'"
  [ "$output" -ge 1 ]
}

# --- SE-552: significado unico del umbral ---

@test "SE-552 AC-12 deja los NO VERIFICADO siempre fuera del estudio y el umbral decide lo concluyente" {
  run bash -c "grep -A1 '^- \\*\\*AC-12' '$S552' | grep -c 'siempre fuera'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*AC-12' '$S552' | grep -c 'concluyente'"
  [ "$output" -ge 1 ]
  run bash -c "grep -A1 '^- \\*\\*AC-12' '$S552' | grep -c 'se limita a los recibos verificados'"
  [ "$output" -eq 0 ]
}

# --- Titulos de tests sin estado operativo ---

@test "ningun titulo de test lleva etiqueta de ronda de revision" {
  run grep -E '^@test "P[0-9]-[0-9]+:' "$BATS_TEST_FILENAME"
  [ "$status" -ne 0 ]
}

# --- SE-553: las reglas deny no cubren escrituras indirectas ---

@test "SE-553 no presenta las reglas Edit Write Bash como garantia suficiente" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run grep -c 'Es una protección real solo si un agente no puede crear o editar ese fichero por su cuenta. Eso lo garantizan estas reglas' "$S553"
  [ "$output" -eq 0 ]
}

@test "SE-553 nombra las vias indirectas de escritura que las reglas no cubren" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -ci 'ruta construida' '$S553'"
  [ "$output" -ge 1 ]
  run bash -c "grep -ci 'interprete\|intérprete' '$S553'"
  [ "$output" -ge 1 ]
}

@test "SE-553 exige un control efectivo del sandbox para las vias indirectas" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -E '^### D[0-9]+\\..*sandbox' '$S553'"
  [ "$status" -eq 0 ]
}

@test "SE-553 tiene un AC negativo que intenta la escritura indirecta" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -E '^- \\*\\*AC-[0-9]+\\.\\*\\*' '$S553' | grep -i 'indirecta' | grep -i 'sandbox'"
  [ "$status" -eq 0 ]
}

@test "SE-553 no declara la concesion protegida hasta probar las vias indirectas" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -ci 'no se presenta como protegida' '$S553'"
  [ "$output" -ge 1 ]
}

# --- SE-551: la premisa del selector tras #1788 ---

@test "SE-551 reconoce que main ya autoselecciona las suites cambiadas (#1788)" {
  run bash -c "grep -c 'ci-changed-suites.sh' '$S551'"
  [ "$output" -ge 1 ]
  run bash -c "grep -c '#1788' '$S551'"
  [ "$output" -ge 1 ]
}

@test "SE-551 no afirma como hueco vigente que una suite cambiada quede fuera" {
  run grep -c 'no entró en la selección de ningún flujo' "$S551"
  [ "$output" -eq 0 ]
  run grep -c 'hizo falta añadir un job de autotest a mano' "$S551"
  [ "$output" -eq 0 ]
}

@test "SE-551 acota el hueco restante a suites cuya pieza cambia sin tocar su test" {
  run bash -c "grep -ci 'sin tocar su test\|sin modificar su test\|sin que cambie su test' '$S551'"
  [ "$output" -ge 1 ]
}

@test "SE-551 D1 ya no propone reimplementar el selector de suites cambiadas" {
  run bash -c "grep -A3 '^### D1' '$S551' | grep -c 'Ya implementado'"
  [ "$output" -ge 1 ]
}

# --- Ronda r1 de la revisora: SE-553 D6/AC-12, SE-551 AC-2 y restos de #1788 ---

@test "SE-553 D6 exige sandbox activado y la salida sin sandbox cerrada" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "sed -n '/^### D6\\./,/^## Criterios/p' '$S553' | grep -ci 'sandbox activado'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^### D6\\./,/^## Criterios/p' '$S553' | grep -ci 'sin sandbox'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^### D6\\./,/^## Criterios/p' '$S553' | grep -c 'allowUnsandboxedCommands'"
  [ "$output" -ge 1 ]
}

@test "SE-553 declara que MCP y plugins quedan fuera del sandbox" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "sed -n '/^### Límite de las reglas/,/^## Lo que he entendido/p' '$S553' | grep -ci 'MCP'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^### Límite de las reglas/,/^## Lo que he entendido/p' '$S553' | grep -ci 'plugin'"
  [ "$output" -ge 1 ]
}

@test "SE-553 AC-12 incluye el intento por la salida sin sandbox como caso negativo" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -E '^- \\*\\*AC-[0-9]+\\.\\*\\*' '$S553' | grep -i 'sin sandbox' | grep -i 'indirecta'"
  [ "$status" -eq 0 ]
}

@test "SE-553 resume el sandbox en el alcance y en el aviso del doctor" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "sed -n '/^### Qué SÍ será/,/^### Qué NO será/p' '$S553' | grep -ci 'sandbox'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^### D4\\./,/^### D5\\./p' '$S553' | grep -ci 'sandbox'"
  [ "$output" -ge 1 ]
}

@test "SE-553 AC-3 cubre el aviso del doctor por sandbox ausente" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "grep -E '^- \\*\\*AC-3\\.\\*\\*' '$S553' | grep -ci 'sandbox'"
  [ "$output" -ge 1 ]
}

@test "SE-551 AC-2 se acota a suites de autoridad o con paso explicito" {
  run bash -c "grep -E '^- \\*\\*AC-2\\.\\*\\*' '$S551' | grep -ci 'autoridad'"
  [ "$output" -ge 1 ]
  run bash -c "grep -E '^- \\*\\*AC-2\\.\\*\\*' '$S551' | grep -ci 'paso'"
  [ "$output" -ge 1 ]
}

@test "SE-551 no lista como entregable lo que #1788 ya hace" {
  run bash -c "sed -n '/^### Qué SÍ será/,/^### Qué NO será/p' '$S551' | grep -c 'Un test cambiado por la PR se ejecuta siempre en esa PR'"
  [ "$output" -eq 0 ]
}

@test "SE-551 no pregunta a la operadora por algo ya implementado en main" {
  run grep -c 'D1 también para suites de lints' "$S551"
  [ "$output" -eq 0 ]
}

@test "SE-551 D3 exige mapeo en .deps.json para suites de autoridad con selector" {
  run bash -c "sed -n '/^### D3\\./,/^### D4\\./p' '$S551' | grep -i 'selector' | grep -i 'deps.json' | grep -i 'autoridad'"
  [ "$status" -eq 0 ]
}

@test "SE-551 AC-2 no excluye de forma ambigua las suites de autoridad con selector" {
  run bash -c "grep -E '^- \\*\\*AC-2\\.\\*\\*' '$S551' | grep -c 'con \`ci_step: selector\` sin mapeo'"
  [ "$output" -eq 0 ]
}

@test "SE-551 escena 1 no presenta como vigente el hueco que #1788 cerro" {
  run bash -c "grep -c 'La CI de PR no la ejecuta porque' '$S551'"
  [ "$output" -eq 0 ]
  run bash -c "grep -c 'sin que su propio test haya corrido' '$S551'"
  [ "$output" -eq 0 ]
}

@test "SE-553 D5 recoge el limite de MCP y plugins y no dice protegida por nada mas" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "sed -n '/^### D5\\./,/^### D6\\./p' '$S553' | grep -ci 'MCP'"
  [ "$output" -ge 1 ]
  run bash -c "sed -n '/^### D5\\./,/^### D6\\./p' '$S553' | grep -c 'y por nada más'"
  [ "$output" -eq 0 ]
}

@test "SE-553 Que NO sera nombra MCP y plugins" {
  S553="$P/SE-553-reglas-deny-de-la-concesion-de-cupula-en-la-instalacion.md"
  run bash -c "sed -n '/^### Qué NO será/,/^## Diseño propuesto/p' '$S553' | grep -ci 'MCP'"
  [ "$output" -ge 1 ]
}
