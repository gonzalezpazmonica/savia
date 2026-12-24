#!/usr/bin/env bats
# SE-576 (APPROVED solo S1): la spec debe decir lo que el código hace y declarar sus límites.
# Hallazgos de la revisión independiente r1, actualizados al aprobar S1.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SPEC="$REPO_ROOT/docs/specs/SE-576-cortex-memoria-de-savia.spec.md"
  export HOME="$BATS_TEST_TMPDIR/home" PROJECT_ROOT="$BATS_TEST_TMPDIR/proj"
  export SAVIA_TEST_MODE=true
  mkdir -p "$HOME" "$PROJECT_ROOT"
}

teardown() {
  rm -rf "${BATS_TEST_TMPDIR:?}/home" "${BATS_TEST_TMPDIR:?}/proj"
}

# Imprime el tramo de la spec entre dos encabezados.
# grep -q cierra la tubería al primer acierto: ese SIGPIPE (141) de sed no es un fallo.
section() { sed -n "/^$1/,/^$2/p" "$SPEC" || [ $? -eq 141 ]; }

# Primera línea de la spec que casa con el patrón.
row() { grep -E -m1 -- "$1" "$SPEC"; }

@test "P1-1: el juez de conflictos figura como lector ciego (ruta fija de otro directorio)" {
  grep -qE 'projects/-[A-Za-z0-9-]+/memory/' "$REPO_ROOT/.claude/agents/memory-conflict-judge.md"
  row '^\| Memoria automática del cliente' | grep -qi 'ruta fija'
  section '### 1.2' '## 2\.' | grep -F 'memory-conflict-judge.md:21-22' | grep -qi 'ningún recuerdo'
}

@test "P1-1: S3 corrige la ruta del juez y un AC prueba que recibe los recuerdos" {
  row '^\| S3 ' | grep -qi 'ruta'
  row '^\| AC-16 ' | grep -qi 'juez'
  row '^\| AC-16 ' | grep -q 'S3'
}

@test "P1-1: la spec no publica rutas personales ni ligadas a una máquina" {
  row '^\| AC-16 ' | grep -q 'proyecto en curso'
  run grep -E '/home/|projects/-' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "P2-1: la sección 4 declara lo que los contratos de Cortex no cubren" {
  section '## 4\.' '## 5\.' | grep -q 'docs/contracts/cycles.md:43-44'
  section '## 4\.' '## 5\.' | grep -q 'NOT_TESTED'
  section '## 4\.' '## 5\.' | grep -qi 'contrato nuevo'
}

@test "P2-1: D2 lo dice a quien decide" {
  row '^\| D2 ' | grep -q 'NOT_TESTED'
}

@test "P2-2: el hook de cebado sale sin almacén en la ruta por defecto, y la spec lo dice" {
  run env -u PROJECT_ROOT bash -c "echo consulta | bash '$REPO_ROOT/.claude/hooks/memory-prime-hook.sh'"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  row '^\| `\.claude/hooks/memory-prime-hook\.sh' | grep -q 'PROJECT_ROOT'
  run row '^\| `\.claude/hooks/memory-prime-hook\.sh.*solo anota accesos'
  [ "$status" -ne 0 ]
}

@test "P2-3: la CLI de Cortex que escribe incluye restore" {
  row '^\| Cortex \(repositorio aparte' | grep -q '`restore`'
}

@test "P2-4: save sin --source se rechaza y la spec no da la lista por cerrada" {
  run bash "$REPO_ROOT/scripts/memory-store.sh" save --type decision --title t --content c
  [ "$status" -ne 0 ]
  [[ "$output" == *"--source required"* ]]
  section '### 1.2' '## 2\.' | grep -qi 'no es exhaustiva'
  for f in eval-workspace.sh:267 session-save.md:86 memory-save.md:57 entity-recall.md:62 \
    memory-feedback-task.sh:87 test-context-eng-improvements.sh:63; do
    section '### 1.2' '## 2\.' | grep -qF "$f"
  done
}

@test "P2-5: ningún slice de entrega queda sin consumidor" {
  run bash -c "grep -E '^\| S[0-9] ' '$SPEC' | awk -F'|' '\$4 ~ /^ *(—|-)? *\$/'"
  [ -z "$output" ]
  section '## 5\.' '## Lo que he entendido' | grep -qi '^Retirada posterior'
}

@test "P2-6: un AC negativo cubre no repetir lo rechazado y borrar el texto" {
  row '^\| AC-15 ' | grep -q 'Negativo'
  row '^\| AC-15 ' | grep -qi 'no se vuelve a preguntar'
  row '^\| AC-15 ' | grep -qi 'huella'
}

@test "P2-7: la spec no corrige un análisis que no está en el repositorio" {
  grep -q '^### 1\.3 Límite de Cortex' "$SPEC"
  run grep -i 'codex' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "R2-1: Savia no sugiere olvidar; olvidar solo lo empieza la persona" {
  section '## 3\.' '## 4\.' | grep -q 'Savia no sugiere olvidar nada'
  row '^\| AC-17 ' | grep -q 'Negativo'
  run grep -E 'propone corregir|propuesta de corrección' "$SPEC"
  [ "$status" -ne 0 ]
}

@test "R2-2: el sí queda ligado al texto, a la sesión y a un solo uso" {
  row '^\| AC-18 ' | grep -q 'Negativo'
  row '^\| AC-18 ' | grep -qi 'otra sesión'
  row '^\| AC-18 ' | grep -qi 'segunda vez'
}

@test "R2-3: con Cortex caído no se entregan copias" {
  row '^6\. Cortex no disponible' | grep -qi 'no se entregan copias'
  run grep -F 'sin verificar»' "$SPEC"
  [ "$status" -ne 0 ]
  row '^\| AC-19 ' | grep -q 'Negativo'
}

@test "R2-4: la utilidad se mide contra la misma tarea sin memoria" {
  row '^\| AC-11 ' | grep -qi 'misma tarea sin memoria'
}

@test "R2-5: S1 propone, aprueba, guarda y lee; la entrega al arrancar es de S2" {
  run bash -c "grep -E '^\| S1 ' '$SPEC' | awk -F'|' '{print \$3}'"
  [[ "$output" == *"sin entrega al arrancar"* ]]
  row '^\| S2 ' | grep -qi 'entrega al arrancar'
  row '^\| AC-20 ' | grep -q 'S2'
}

@test "R2-6: el inventario dice que el fallo de la captura además frena el reintento" {
  grep -q 'date +%s > "$RATE_LIMIT_FILE"' "$REPO_ROOT/.claude/hooks/memory-auto-capture.sh"
  row '^\| `memory-auto-capture\.sh' | grep -qi 'límite de frecuencia'
}

@test "CC-1: Claude Code es el caso principal y va antes del inventario" {
  local cc inv
  cc=$(grep -n -m1 '^## En Claude Code' "$SPEC" | cut -d: -f1)
  inv=$(grep -n -m1 '^## 1\. Inventario' "$SPEC" | cut -d: -f1)
  [ -n "$cc" ]
  [ "$cc" -lt "$inv" ]
  section '## En Claude Code' '## 1\.' | grep -qF '«¿Cómo lo planteas para cuando operemos por aquí, por Claude Code'
  section '## En Claude Code' '## 1\.' | grep -q 'no capturas'
}

@test "CC-2: sin nadie delante no se pregunta ni se guarda" {
  section '### Sesiones sin nadie delante' '### Una sola' | grep -q 'claude -p'
  row '^\| AC-22 ' | grep -q 'Negativo'
  row '^\| AC-21 ' | grep -qi 'turno que arranca solo'
}

@test "CC-3: lo no probado se declara y S1 nace apagado" {
  section '### Comprobado y por comprobar' '### Prueba' | grep -q 'Sin probar'
  section '## Slice S1' '## Criterios' | grep -qi 'apagado de fábrica'
  section '## Slice S1' '## Criterios' | grep -qi 'vuelta atrás'
  section '### «Recuerda que…»' '### Cuándo pregunta' | grep -qF 'lo aprobó expresamente el 2026-12-24'
}

@test "CC-4 negativo: la aprobación alcanza solo a S1 y consta la respuesta" {
  grep -q '^status: APPROVED' "$SPEC"
  grep -q '^approved_slices: \[S1\]' "$SPEC"
  section '### Confirmación del prototipo' '## Slice S1' | grep -qF '«Sí, construirlo»'
  grep -qF 'S2 a S5 no están aprobados' "$SPEC"
}

@test "R2-7: el prototipo no pone frases por la persona ni va a la red" {
  local proto="$REPO_ROOT/docs/specs/assets/SE-576-prototipo.html"
  grep -q "default-src 'none'" "$proto"
  grep -q 'Tú puedes decir' "$proto"
  run grep -E 'Olvida el |Gracias, ya está|https?://' "$proto"
  [ "$status" -ne 0 ]
}

@test "R3-1 negativo: la huella del texto no es la clave de repetición de observe" {
  run grep -F "la huella del texto es la clave de repetición" "$SPEC"
  [ "$status" -ne 0 ]
  section "## 3\." "## 4\." | grep -qF 'El número de un solo uso es la `idempotency_key` de `observe`'
  section "## 3\." "## 4\." | grep -qF '`source_ref` y `observed_at` se fijan al crear el pendiente'
}

@test "R3-1: el texto repetido se resuelve mirando los vigentes, bajo el candado" {
  row "^\| El mismo texto en las dos" | grep -qF "mira los vigentes"
  row "^\| El mismo texto en las dos" | grep -qF "candado"
  section "## 3\." "## 4\." | grep -qF "«Ya lo recuerdo: es el recuerdo N.»"
}

@test "R3-1 negativo: Guardado solo sale tras comprobar el registro y el fallo se dice" {
  local paso
  paso="$(section "## 3\." "## 4\.")"
  [[ "$paso" == *"«Guardado» solo sale después de comprobar"* ]]
  [[ "$paso" == *"«No se ha guardado: no puedo escribir en tu memoria.»"* ]]
  [[ "$paso" == *"«No puedo confirmar que se haya guardado.»"* ]]
}

@test "R3-1 negativo: AC-25 a AC-27 cubren texto vigente, olvidado y observe con error" {
  row "^\| AC-25 " | grep -q "Negativo.*ya vigente"
  row "^\| AC-26 " | grep -q "Negativo.*olvidado"
  row "^\| AC-27 " | grep -q "Negativo.*observe.*error"
  local obligatorias ac
  obligatorias="$(row "^\*\*Pruebas negativas obligatorias")"
  for ac in AC-25 AC-26 AC-27; do
    [[ "$obligatorias" == *"$ac"* ]]
    row "^\| $ac " | grep -q "| S1 |"
  done
}

@test "R3-3 negativo: claude -p solo está sin preguntar si no hay receptor de permisos" {
  row '^\| `claude -p` y trabajos' | grep -qF 'receptor de permisos'
  row '^\| `claude -p` y trabajos' | grep -qF 'cualquier otro valor, o ninguno, bloquea'
  row '^\| El hook recibe la respuesta' | grep -qF '`claude -p` sin receptor de permisos no puede preguntar'
  row '^\| AC-22 ' | grep -qF 'con y sin receptor de permisos'
  grep -F 'Sin interfaz (`claude -p`' "$REPO_ROOT/docs/research/20261224-se576-sonda-ac3-ac4.md" |
    grep -qF 'sin receptor de permisos'
}

@test "R3-4 negativo: AC-6 habla de Cortex caído con el interruptor encendido" {
  local ac6
  ac6="$(row '^\| AC-6 ')"
  [[ "$ac6" == *"interruptor encendido"* ]]
  [[ "$ac6" != *"o apagado"* ]]
  [[ "$ac6" == *"Con el interruptor apagado no aplica"* ]]
}

@test "R3-6: la prueba del móvil dice qué pasa si fallan los pasos 5 y 6" {
  local prueba
  prueba="$(section '### Prueba de cinco minutos' '### En qué se aparta')"
  [[ "$prueba" == *"Si falla el paso 5,"* ]]
  [[ "$prueba" == *"Si falla el paso 6,"* ]]
}

@test "R4-1 negativo: recuerda que programado queda sin contestar, no se guarda y tiene tope" {
  local r
  r="$(section '### «Recuerda que…»' '### Cuándo pregunta')"
  [[ "$r" == *"tarea programada"* ]]
  [[ "$r" == *"sin contestar y no se guarda"* ]]
  [[ "$r" == *"la sesión queda esperando"* ]]
  [[ "$r" == *"tres preguntas al día"* ]]
  [[ "$r" == *"mismo filtro"* ]]
  row '^\| AC-21 ' | grep -qF 'sin «Guardar»'
  row '^\| AC-28 ' | grep -q 'Negativo'
  row '^\*\*Pruebas negativas obligatorias' | grep -qF 'AC-28'
  row '^\| D6 ' | grep -qF '2026-12-24'
}

@test "R4-2 negativo: AC-22 dice qué señales corta y qué queda sin cubrir" {
  row '^\| AC-22 ' | grep -qF 'CLAUDE_CODE_SESSION_ATTENDED'
  row '^\| AC-22 ' | grep -qF 'CLAUDE_JOB_DIR'
  local resto
  resto="$(section '#### Lo que AC-22 no cubre' '### Una sola')"
  [[ "$resto" == *"programad"* ]]
  [[ "$resto" == *"attach"* ]]
  [[ "$resto" == *"programa que maneja un terminal"* ]]
  [[ "$resto" == *"no están documentadas"* ]]
}

@test "revisión r1: el LOG, la guía y la nota de plan dicen lo construido" {
  run grep -E 'queda fuera por la regla de parada' "$REPO_ROOT/docs/propuestas/LOG.d/SE-576-APPROVED.md"
  [ "$status" -ne 0 ]
  local guia="$REPO_ROOT/docs/guides/guide-cortex-memory.md"
  run grep -E 'se entregan aparte|poner los cuatro hooks' "$guia"
  [ "$status" -ne 0 ]
  grep -qF 'ya vienen en la rama' "$guia"
  local plan="$REPO_ROOT/docs/propuestas/planning.d/SE-576.json"
  run grep -F 'con los hooks en parche' "$plan"
  [ "$status" -ne 0 ]
  grep -qF 'registro' "$plan"
}

@test "revisión r1: la spec dice cuándo caduca lo pedido y qué hace Ahora no tras un rechazo" {
  local r
  r="$(section '### «Recuerda que…»' '### Cuándo pregunta')"
  [[ "$r" == *"caduca al cambiar el día"* ]]
  [[ "$r" == *"«Ahora no» sobre un texto ya rechazado no lo deja pendiente"* ]]
}
