---
id: SE-552
title: "SE-552 — Recibos de merge-sprint fieles al veredicto independiente ligado al SHA"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-03
author: Savia
phase: A
risk: L4
human_surface: true
related_specs: [SE-433, SE-488, SE-474, SE-362]
origin: "Decisión del operador del 2026-12-03 sobre el estudio de «ejecución verificable»: no arrancarlo hasta comprobar que cada recibo conserva fielmente el veredicto independiente ligado al SHA. Hueco conocido de la consolidación de Labs del 2026-11-23 (ítem 5): una inyección en el registro de revisiones permite que un HOLD conste como APPROVE. Solo spec, sin implementar."
timeline:
  - from: "2026-12-03"
    learned: "2026-12-03"
    value: "PROPOSED"
    source: "orquestadora, 2026-12-03"
---
# SE-552 — Recibos de merge-sprint fieles al veredicto independiente ligado al SHA

> **Estado: PROPOSED. No implementada.** `scripts/merge-sprint.sh` es núcleo de gobernanza y esta spec **no lo toca ni lo modifica**: propone verificaciones que lo leen desde fuera y, aparte, cambios que el operador decide. Es la precondición del estudio «ejecución verificable»; el estudio no arranca hasta que se cumpla.

## Problema

Un merge-sprint fusiona PR en serie bajo un grant. Cada fusión deja un recibo: la entrada `MERGED` del ledger (`pr`, `digest`, `grant`, `tier`, `head`, `merge_commit`, `equivalence`, y según el caso `judge_ref`, `resolver_blob` y `registry_hashes`) más las revisiones que la autorizaron en `reviews.jsonl` y las copias de los informes. El recibo solo vale si dice lo que la revisora independiente dijo, sobre el SHA que se fusionó.

Cómo funciona hoy `review-register` (leído en `scripts/merge-sprint.sh`, no inferido):

- Toma **solo la primera línea** del informe (`head -1`) y la valida con una gramática cerrada (`VERDICT: APPROVE|HOLD pr=… sha=<40 hex> role=… tier=… reviewer=… author=… p0=… p1=… p2=… p2_blocking=…`). Un APPROVE con `p0`, `p1` o `p2_blocking` distinto de cero se degrada a HOLD. El resto del informe no se mira.
- Comprueba que el `pr` del veredicto coincide con el argumento y que `reviewer` no es el autor ni una cuenta de la orquestadora. Pero `reviewer`, `author` y `role` los **declara el propio informe**: no hay firma ni identidad ligada.
- Copia el informe a `reviews/<pr>-<sha>-<role>-<hash>.md`, escribe una línea JSON codificada con `json.dumps` en `reviews.jsonl` y la encadena (`prev` = sha256 de la línea anterior). La cadena detecta ediciones y borrados intermedios, **no** autentica al escritor: quien pueda escribir el directorio de estado puede recalcular toda la cadena.
- `reviews_ok` exige, para `(pr, sha)`, APPROVE de `correctness` (y de `security` en tier ≥ 3), ningún HOLD y el hash de cada copia intacto. `hold_blocks` añade el caso de un HOLD posterior.

El hueco conocido (Labs, 2026-11-23, ítem 5): una inyección en el registro de revisiones hace que un HOLD conste como APPROVE. La entrada exacta de la inyección no está reproducida en esta spec; reproducirla con una prueba es el primer paso de S1 (no se afirma más de lo comprobado). Lo que sí se puede decir ya: el veredicto depende de una línea que el informe se auto-declara, y el cuerpo del informe puede decir otra cosa.

## Lo que he entendido

### Escenas

Sin confirmar por la operadora. No aprueban nada.

1. Son las 23:00, un informe empieza con `VERDICT: APPROVE …` y su cuerpo lista dos bloqueantes. El registro dice APPROVE. Un control sin red marca la discrepancia entre primera línea y cuerpo antes del grant.
2. Son las 23:30, alguien con acceso al directorio de estado edita `reviews.jsonl`, cambia `HOLD` por `APPROVE` y recalcula la cadena. `verify-ledger` dice «íntegro». Un control que relee cada copia del informe y la reparsea detecta que el informe sigue diciendo HOLD.
3. Son las 8:00, el operador mira un recibo y pregunta «¿este MERGED lo autorizó una revisora que vio este SHA?». Hoy hay que cruzar a mano ledger, registro e informes. Con el control, un comando responde sí/no por PR y explica por qué.
4. Son las 9:00, una PR se fusiona con un SHA distinto del revisado porque el re-sync lo cambió (equivalencia). El MERGED guarda solo la cabeza fusionada (`head`) y el `digest` del manifiesto; no guarda el SHA revisado. El manifiesto (`manifest.json`) es un único fichero que cada `plan` sobrescribe (`merge-sprint.sh:30` y `:322`), y el ledger no conserva la cabeza revisada (GRANT y RUN registran `digest` y número de candidatas). Por tanto el manifiesto ligado por `digest` solo existe para el sprint vigente: para todos los sprints anteriores, que es el caso normal, falta. Ahí el control no puede dar OK por omisión ni marcar todo NO VERIFICADO sin decirlo: lo intenta reconstruir desde `reviews.jsonl` (ver V5 y Pregunta 5) y, si no puede, informa cuántos recibos quedan sin verificar y por qué.
5. Son las 10:00, el operador quiere saber si tener recibo reduce las correcciones posteriores. El estudio no se lanza: antes pasan los controles de las escenas 1-4. Si no pasan, el estudio mediría recibos no fieles.

### Palabras de la persona

Pendiente en esta spec. La decisión que la origina está registrada en el origen («no arrancar el estudio hasta comprobar que cada recibo conserva fielmente el veredicto independiente ligado al SHA»); el operador la confirmará con su respuesta literal y fecha tras la pregunta interactiva. No se inventa.

### Confirmación

fecha: pendiente
respuesta: pendiente

### Qué SÍ será

- Un auditor de recibos de solo lectura, sin red, fuera de `merge-sprint.sh`.
- Un diseño del estudio de correcciones posteriores con criterio de refutación escrito antes.
- Una lista de cambios posibles al registro que decide el operador.

### Qué NO será

- No modifica `scripts/merge-sprint.sh`, `risk-tier.py`, `.github/` ni la política. Los cambios al registro van como propuesta (Preguntas 1 y 2).
- No sustituye la revisión humana ni autoriza fusiones.
- No arranca el estudio.

## Diseño propuesto

### V. Verificaciones sin red (V1-V7)

Un guion nuevo y de solo lectura, `scripts/merge-receipts-audit.py <dir-estado>`, que lee ledger, registros y copias y usa git local. Sin red, sin `gh`. Fail-closed: cualquier fichero ilegible o campo inesperado es fallo.

- **V1. Reparseo de la copia.** Para cada entrada de `reviews.jsonl`, releer la copia, comprobar el hash y volver a parsear su primera línea con la misma gramática. `verdict`, `pr`, `sha`, `role`, `tier`, `reviewer` y `author` deben coincidir con la entrada del registro. Límite: la copia del informe, su `hash` y `reviews.jsonl` viven en el mismo directorio de estado; quien pueda reescribir todo a la vez (informe, hash y cadena) no es detectado por V1. Detecta la edición de una sola de las piezas, no la reescritura coordinada.
- **V2. Primera línea contra cuerpo.** Si la primera línea es APPROVE y el cuerpo contiene líneas de veredicto distintas (`VERDICT:` más abajo, `HOLD`, `P0`/`P1` o `bloqueante` con recuento mayor que cero), la entrada se marca como discrepante.
- **V3. Esquema cerrado.** Cada línea del registro es JSON con exactamente las claves esperadas, tipos correctos (`pr` es entero en `reviews.jsonl` y cadena en el ledger: el auditor normaliza ambos a entero antes de cruzarlos), `sha` de 40 hex y sin caracteres de control ni saltos de línea en ningún valor. Un campo extra o un valor con salto de línea falla.
- **V4. Recibo contra registro.** El SHA revisado no está en el MERGED. Se obtiene por V5 (manifiesto si el `digest` es el del sprint vigente; si no, reconstrucción desde `reviews.jsonl`). Cada `MERGED` del ledger tiene, para ese SHA revisado, las revisiones exigidas por su tier (correctness; más security si tier ≥ 3), todas APPROVE, íntegras, sin HOLD posterior (misma semántica que `hold_blocks`), y con revisora no autora.
- **V5. SHA ligado.** Cabeza fusionada = `head` del MERGED. SHA revisado, por este orden y declarando cuál se usó en cada recibo: (1) el `head` del manifiesto, solo si el `sha` del fichero vigente coincide con el `digest` del MERGED (únicamente el sprint vigente, porque cada `plan` sobrescribe `manifest.json`); (2) si no, reconstrucción desde `reviews.jsonl` cortado en el `ts` del GRANT de ese `digest` (cota superior, no el momento del `plan`): se reúnen como candidatas todas las cabezas con revisión que pasa `reviews_ok`, sin HOLD para ese SHA, con `ts` ≤ GRANT, sin filtrar por ascendencia (el núcleo admite cabezas equivalentes por árbol que no descienden de la revisada, y el auto-rebase puede reescribir la cabeza entre `plan` y GRANT). Con una sola candidata y ascendiente de `head` o igual a ella sale «reconstruido». Con una sola candidata que no es ascendiente de `head` sale DISCREPANTE. Con más de una candidata sale «NO VERIFICADO: ambiguo»: el manifiesto no guarda la hora del `plan` y el GRANT solo da una cota superior, así que el auditor no distingue una revisión registrada antes del `plan` de otra registrada entre el `plan` y el GRANT; elegir la más reciente podría dar un falso OK justo sobre qué SHA autorizó la fusión. Una PR revisada, rebasada y re-revisada cae aquí. Solo archivar el manifiesto con su hora (opción B de la pregunta 5) cierra esa ambigüedad. Con `git merge-base --is-ancestor` local se comprueba la ascendencia; un SHA que git local no conoce, o sin manifiesto ni entrada reconstruible, es «NO VERIFICADO», nunca «bien». La salida resume los recibos por vía usada (manifiesto, reconstruido, no verificado). Criterio más estricto a propósito que el del núcleo: `merge-sprint.sh` acepta como equivalente un árbol igual a `merge(revisado, main)` (`equiv_tree`, `head_equivalent`), sin exigir ascendencia; V5 exige ascendencia, de modo que una cabeza recreada con el mismo árbol es DISCREPANTE aquí aunque el núcleo la admita. Alinear V5 con la equivalencia del núcleo es una opción de implementación que decide la operadora.
- **V6. Monotonía.** Los `ts` del registro y del ledger no retroceden; `ts_epoch` del juez coincide con `ts`.
- **V7. Cadena.** Reutiliza lo que ya hace `verify-ledger` y lo informa junto al resto, sin sustituirlo.

Salida: una línea por recibo con `OK`, `DISCREPANTE` o `NO VERIFICADO` y el motivo; código de salida ≠ 0 si hay alguno que no sea OK.

### Propuestas que decide el operador

- **P1. Ligar la revisora a una identidad.** Que el informe lleve una firma o una referencia verificable (p. ej. el id de la revisión en GitHub guardado como dato, comprobable cuando haya red). Cambia `review-register`: núcleo de gobernanza.
- **P2. Exigir que primera línea y cuerpo coincidan.** Que `review-register` rechace un informe cuyo cuerpo contradiga la primera línea (V2 hecha puerta). Cambia `merge-sprint.sh`.
- **P3. Registro con escritor único.** Que solo un proceso con una cuenta propia escriba `reviews.jsonl`, en vez de cualquiera con acceso al directorio.

### Diseño del estudio (no se arranca)

- **Pregunta.** ¿Las fusiones con recibo íntegro tienen menos correcciones posteriores que las fusiones sin recibo?
- **Unidad.** Una PR fusionada en main durante el periodo. «Con recibo»: pasa V1-V7 en el auditor. «Sin recibo»: fusionada fuera de merge-sprint.
- **Resultado.** «Corrección posterior»: commit en main, dentro de 7 y de 14 días tras la fusión, que referencia la PR (`#N`), o que revierte, o con prefijo `fix` y que toca al menos la mitad de los ficheros de la PR. Se fija la definición antes de mirar datos; se mide a 7 y a 14 días por separado.
- **Estimación.** Tasa = correcciones / fusiones, con intervalo de Wilson al 95 % para cada grupo.
- **Refutación.** La hipótesis «el recibo reduce las correcciones» se refuta si las tasas son iguales con intervalos solapados a 7 y a 14 días. Si no solapan y con recibo es menor, se sostiene sin concluir causalidad (selección: las PR de merge-sprint no son una muestra aleatoria). Si hay pocas PR en un grupo para que el intervalo sea informativo, el resultado es «no concluyente», no «igual».
- **Controles.** Estratificar por tier y por tamaño del diff; informar los grupos con su n. Con el tope de 6 PR al día hay unas 80 PR por ventana de 14 días: el estudio puede ser no concluyente, y la spec lo dice de antemano.
- **Fuera.** Sin red salvo para listar las PR; el cálculo es local y reproducible con un guion.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El auditor, sobre un estado de prueba generado por `review-register` real con revisiones válidas, devuelve OK en todos los recibos y sale 0.
- **AC-2.** Comprueba que el repositorio no cambia `scripts/merge-sprint.sh` (diff vacío en la PR de implementación).
- **AC-3.** El auditor funciona sin red (ejecutado con la red desactivada, mismo resultado).

Casos negativos, cada uno con un estado de prueba fabricado:

- **AC-4.** Registro con `HOLD` cambiado a `APPROVE` y cadena recalculada: V1 lo marca DISCREPANTE aunque `verify-ledger` diga «íntegro».
- **AC-5.** Informe con primera línea APPROVE y cuerpo con bloqueantes: V2 lo marca.
- **AC-6.** Línea del registro con clave extra, valor con salto de línea o `sha` mal formado: V3 falla.
- **AC-7.** `MERGED` sin la revisión `security` en tier ≥ 3: V4 falla.
- **AC-8.** Revisora igual al autor, o cuenta de la orquestadora: V4 falla.
- **AC-9.** `head` desconocido para git local: NO VERIFICADO, salida ≠ 0.
- **AC-10.** Fichero de registro ilegible o ausente cuando el ledger tiene `MERGED`: fallo, no «sin hallazgos».
- **AC-11.** Una reproducción del hueco de Labs (inyección en el registro) se escribe como prueba en rojo antes que cualquier arreglo, y el auditor la detecta.
- **AC-12.** El estudio no se lanza si el auditor devuelve DISCREPANTE en algún recibo del periodo. Los recibos NO VERIFICADO quedan siempre fuera del estudio, se cuentan y se declaran, y nunca se tratan como OK. El umbral que fije la operadora (Pregunta 5) solo decide si el resultado es concluyente: por encima, el estudio se declara no concluyente.
- **AC-13.** Estado de prueba con dos `plan` sucesivos y `MERGED` de ambos: el auditor no da OK por omisión a los del primero ni marca todo NO VERIFICADO sin decirlo; informa, por vía usada (manifiesto, reconstruido, no verificado), cuántos recibos hay de cada una. Caso revisada, rebasada y re-revisada (dos APPROVE de cabezas distintas, ascendientes o no de la fusionada) o con cualquier revisión adicional: sale «NO VERIFICADO: ambiguo», porque la hora del `plan` no está registrada (el corte es el `ts` del GRANT, solo una cota); con una sola candidata ascendiente o igual sale «reconstruido». Caso negativo: el manifiesto lleva una revisión no ascendiente de la cabeza fusionada (equivalente por árbol) y se registra una re-revisión entre el `plan` y el GRANT: el resultado esperado es ambiguo, nunca «reconstruido»; con una sola candidata que no es ascendiente, DISCREPANTE.

## Slice S0 — Prototipo navegable

prototipo: salida del auditor sobre un estado de prueba con un recibo bueno y tres fabricados (HOLD→APPROVE, cuerpo contradictorio, SHA desconocido), tal como la leería el operador.

### Confirmación del prototipo

fecha: pendiente
respuesta: pendiente

## Fuera de alcance

- Modificar `scripts/merge-sprint.sh`, la política o el grant.
- Autenticación criptográfica de la revisora (P1 se decide aparte).
- Revisar el contenido técnico de las PR.
- Lanzar el estudio.

## Riesgos

- **Falsa confianza.** Un auditor sin red no prueba que la revisora fuera independiente de verdad; prueba que el recibo conserva lo que el informe decía. Se dice en la cabecera del guion.
- **Núcleo de autoridad.** Aunque el auditor no toca el núcleo, juzga recibos de fusión. TDD cruzado (tests de Claude y de un segundo proveedor) y revisión humana de la PR concreta (SE-362).
- **Estudio no concluyente.** n pequeño. Se acepta y se declara.
- **Hueco no reproducido.** Si no se logra reproducir la inyección de Labs, se documenta como no reproducido, sin cerrarlo por suposición.

## Preguntas para la operadora

1. **¿Qué hacer con la primera línea autodeclarada?**
   - A. Auditor externo ahora, y decidir P2 con sus resultados (recomendada).
   - B. Cambiar `review-register` ya para exigir coherencia cuerpo-primera línea.
   - C. Dejarlo como está y documentar el límite.
2. **¿Ligar la revisora a una identidad verificable (P1)?**
   - A. Más adelante, con SE-488 como modelo (recomendada).
   - B. Ahora.
   - C. No.
3. **¿Sobre qué ventana se estudia?**
   - A. 7 y 14 días, tal como se pidió (recomendada).
   - B. Solo 14 días.
4. **¿Cómo se entiende «refutar con intervalos solapados»?**
   - A. Se refuta que el recibo reduzca las correcciones (recomendada; es la lectura de esta spec).
   - B. Se refuta que las tasas difieran de forma relevante.
5. **¿Cómo conoce el auditor el SHA revisado de los recibos de sprints anteriores?** Hecho de partida: cada `plan` sobrescribe `manifest.json` y el MERGED no guarda el SHA revisado, así que el manifiesto solo cubre el sprint vigente. Un estudio de 7 a 14 días abarca varios sprints. Fija además el umbral de recibos NO VERIFICADO que hace el estudio no concluyente (AC-12).
   - A. Reconstruirlo desde `reviews.jsonl` inspirada en la regla de `plan` (`merge-sprint.sh:280-296`) pero más estricta, cortado en el `ts` del GRANT de ese `digest`. Cuenta como candidatas todas las cabezas con revisión válida, sin filtrar por ascendencia, y solo reconstruye cuando hay una sola candidata ascendiente de la `head` fusionada o igual; con más de una sale «NO VERIFICADO: ambiguo», porque la hora del `plan` no se conserva. Cubre del todo solo los sprints sin re-revisiones y no toca el núcleo. Riesgo: es una inferencia, no un dato registrado.
   - B. Archivar el manifiesto por `digest` en cada `plan`, o guardar `reviewed_sha` en el MERGED. Es el único camino en el que el dato queda registrado en origen y no hay ambigüedad. Coste: modifica `scripts/merge-sprint.sh`, núcleo de gobernanza, que decide la operadora y exige revisión humana de la PR (SE-362); y no recupera los sprints ya ejecutados, solo los futuros.
   - C. Limitar el estudio a los sprints futuros, sin tocar el núcleo ni reconstruir nada: usa lo que haya en el manifiesto vigente mientras no se archive. Coste: no hay datos hasta que se acumulen varios sprints, y sin B los recibos futuros tampoco sobreviven al siguiente `plan`; en la práctica C solo funciona si se combina con B o con una auditoría tras cada sprint.
   - Recomendación: A para empezar, porque es la única que da cobertura hoy sin tocar el núcleo, y declarar el porcentaje de recibos ambiguos antes de fiarse del estudio. B es mejor a medio plazo y se decide aparte; C sola no arranca el estudio. Si el porcentaje ambiguo fuese alto, la recomendación pasa a B.

## Dependencias y relación

- Parte de SE-433 (merge-sprint) y SE-488 (recibos de aprobación por fusión); no los modifica.
- Bloquea el estudio de «ejecución verificable».
- Puerta de comprensión: escenas y prototipo sin confirmar; ver `docs/rules/domain/comprehension-gate.md`.
