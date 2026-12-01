---
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-11-28
author: Savia
phase: D
risk: L2
human_surface: true
related_specs: [SE-482, SE-489, SE-485, SE-410, SE-335, SE-505]
origin: "Análisis de NVIDIA/auto-ontology del 2026-11-28 (commit 086b25ec1d, Apache-2.0), idea check_answerable: medir la cobertura antes de responder y preguntar si falta. Se adopta la idea, no el software. Adopción decidida por la operadora por pregunta interactiva el 2026-11-28. Código de vault_rag leído en main 232c55af6."
resource: https://github.com/NVIDIA/auto-ontology/tree/086b25ec1d
timeline:
  - from: "2026-11-28"
    learned: "2026-11-28"
    value: "PROPOSED"
    source: "orquestadora; decisión de adopción de la operadora en pregunta interactiva del 2026-11-28; escenas confirmadas por la operadora el 2026-11-28 («Sí, es eso»); prototipo de S0 pendiente"
---
# SE-541 — Gate de «no cubierto» antes de responder desde las cúpulas

> **Qué es y qué no es.** Cuando las cúpulas no tienen ninguna nota que cubra algo que la persona pregunta, Savia lo dice («no hay nota que cubra X») y pide la fuente, en vez de responder con lo que más se parezca. No crea autoridad: no decide qué es verdad (SE-482: recuperar no es verdad), solo distingue «encontré» de «no encontré». No instala nada.

## Problema (verificado en main 232c55af6, 2026-11-28)

Rutas relativas a `projects/savia-vaults/`.

1. **`vault_rag` siempre devuelve los k mejores, cubran o no la pregunta.** El camino por defecto (`src/server/mcp.ts:445-470`, sin `route`) llama a `RagService.search()`, que recorta a `k` (`src/rag/service.ts:713`) y fusiona por rango o por coseno (`src/rag/retriever.ts:178-206`) sin ningún umbral. Una pregunta sobre algo que ninguna cúpula trata recibe igualmente 8 fragmentos con su `score`.
2. **El `score` no sirve como umbral.** En la fusión por rango es un RRF (`retriever.ts:178`: «los scores no son comparables entre índices»); solo la fusión por coseno da un valor con escala. Un corte fijo sobre `score` mezclaría escalas.
3. **La única señal de «no está» es para identificadores literales.** `service.ts:730-731` añade el aviso `IDENTIFIER_NOT_FOUND` («identificador no encontrado literalmente», `src/search/identifiers.ts:7`) cuando un identificador de la consulta (SE-485 R4) no aparece en ningún fragmento. Para un concepto («la política de vacaciones del cliente») no hay nada.
4. **La abstención existe solo en una ruta opcional.** `abstain` lo emite la ruta M5 de SE-489 únicamente con `asOf` (`src/retrieval/routes/m5-graph.ts:297`), y `format.ts:39` solo lo saca con `route`. El banco de SE-489 ya mide abstención correcta y falso rechazo (`src/retrieval/evidence-eval.ts:190-205`, casos `must_abstain`, con particiones `dev` y `test`), pero nada en el camino por defecto lo aplica.
5. **El protocolo de Savia ordena, pero no corta.** `docs/rules/domain/knowledge-discovery-priority.md` fija el orden cúpulas → memoria → grafo → grep, sin decir qué hacer cuando las cúpulas no cubren la pregunta. El resultado habitual es una respuesta armada con fragmentos vecinos.

## Decisión de la operadora (2026-11-28, pregunta interactiva)

> «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto»

Esta spec cubre «Gate de no cubierto». El esquema va en la enmienda R7 de SE-481 y el estado `certified` en la enmienda de SE-086; no comparten consumidor con esta (ver la enmienda de SE-086).

## Lo que he entendido

> **Escenas confirmadas.** Las escribió la orquestadora a partir de la decisión del 2026-11-28 y la operadora las confirmó por pregunta interactiva el mismo día (ver «Confirmación»). Falta la confirmación del prototipo de S0 antes de poner S1 en curso.

### Qué ve la persona hoy

Pregunta algo a Savia; Savia busca en las cúpulas, recibe fragmentos que se parecen y responde con seguridad aunque ninguno trate lo que se preguntó. La persona no sabe si la respuesta sale de una nota o de un parecido.

### Qué verá la persona con esta spec

Cuando no hay nota que cubra la pregunta, una frase al principio de la respuesta que lo dice, qué parte no está cubierta y qué puede hacer (darle la fuente, o autorizar que busque en otra capa). Cuando sí hay, la respuesta de siempre con su cita.

### Escenas

1. Son las 9:10. Preguntas «¿qué decidimos sobre el formato de las facturas del proyecto piloto?». Ninguna nota de las cúpulas lo trata. Savia contesta: «No hay ninguna nota en las cúpulas que cubra el formato de las facturas del proyecto piloto. Lo más cercano es una nota sobre la numeración de pedidos, que no responde a esto. ¿Me dices dónde está la decisión o la busco en la memoria?». No inventa una decisión.
2. Preguntas por dos cosas a la vez: el plazo de entrega del piloto y quién lo aprueba. Hay una nota con el plazo y ninguna con la aprobación. Savia responde el plazo con su cita y añade: «Lo de quién lo aprueba no está cubierto en las cúpulas».
3. Preguntas por «SE-489 M5». La nota existe y lo trata literalmente. Savia responde con la cita, sin ningún aviso: el gate no estorba cuando hay cobertura.
4. Escribes «da igual, contesta con lo que tengas». Savia contesta con los fragmentos que hay, y la primera línea sigue diciendo que no están cubiertos por una nota que trate el tema. Tu orden cambia qué hace, no lo que te dice.

### Palabras de la persona

> «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto» — 2026-11-28 (pregunta interactiva sobre qué adoptar)

### Qué SÍ será

- Una señal por consulta en la salida de `vault_rag`: `coverage` con `covered`, `partial` o `not_covered`, y la lista de términos no cubiertos.
- Una regla en el protocolo de respuesta de Savia: con `not_covered` o `partial`, la primera línea lo dice en lenguaje llano y propone el paso siguiente.
- Un criterio de cobertura medido con el banco de SE-489 antes de activarse.

### Qué NO será

- No decide si un fragmento es verdadero ni lo resume; eso es SE-482.
- No quita fragmentos de la salida de `vault_rag`: añade la señal, no filtra.
- No usa un juez LLM para decidir la cobertura: el criterio es determinista.
- No busca fuera de las cúpulas por su cuenta: propone y espera.

### Confirmación

- fecha: 2026-11-28
- respuesta: «Sí, es eso». Respuesta de la operadora, por pregunta interactiva, a las escenas 1 a 4 tal como figuran arriba.

## Slice S0 — Prototipo navegable

- prototipo: un guion de solo lectura que, para 10 preguntas reales de la persona (5 que las cúpulas cubren y 5 que no, elegidas por ella), enseña lado a lado la respuesta de hoy y la que daría el gate, con la frase exacta de la primera línea. Lo usa en su terminal o lo lee en un fichero de `output/`. Además, S0 mide el criterio de cobertura sobre la partición `dev` del banco de SE-489 (casos `must_abstain` y casos con evidencia requerida) y fija el criterio **antes** de mirar la partición `test`.

### Confirmación del prototipo

- fecha: pendiente (obligatoria antes de poner S1 en curso)
- respuesta: pendiente

## Qué decide esta spec

### D1 — Criterio de cobertura determinista

Para cada consulta, se extraen los términos de contenido (sin palabras vacías; los identificadores siguen el camino de SE-485). Un término está **cubierto** si al menos un fragmento devuelto lo contiene literalmente o por una variante declarada (plural, alias del frontmatter), **o** si la fusión es por coseno y el mejor coseno del fragmento que lo menciona supera el suelo medido en S0. `covered` = todos los términos cubiertos; `partial` = alguno; `not_covered` = ninguno, o cero fragmentos. Nunca se usa el `score` RRF como umbral (problema 2).

### D2 — Señal en `vault_rag`

Cada resultado añade `coverage: { status, uncovered: [términos] }` en `lean` y `full`. Sin cambio en los fragmentos devueltos. Si el cálculo falla, `coverage: { status: "unknown" }`, nunca `covered`.

### D3 — Regla de respuesta

`knowledge-discovery-priority.md` gana un punto: con `not_covered`, Savia no responde al fondo desde las cúpulas; dice qué no está cubierto, enseña como mucho el fragmento más cercano marcado como «no responde a esto» y propone el paso siguiente (fuente de la persona, o la capa siguiente del orden). Con `partial`, responde lo cubierto con cita y nombra lo no cubierto. Con `unknown`, lo trata como `not_covered`. La orden de la persona de responder igualmente cambia qué hace (escena 4), no la primera línea.

### D4 — Medición con el banco existente

El criterio se elige en la partición `dev` y se informa en `test` con las métricas que ya existen: `correctAbstention` en casos `must_abstain` y `falseAbstention` en los demás. Criterio de descarte, fijado antes de medir: si en `test` el falso rechazo supera a la abstención correcta ganada respecto a hoy, el gate no se activa y se documenta.

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Prototipo de 10 preguntas y medición en `dev` (arriba) | 1 |
| S1 | D1 y D2 en el servidor, con tests; informe en `test` (D4) | 2 |
| S2 | D3 en la regla y en los dos frontends (texto compartido) | 2 |

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | Una consulta sobre un tema que ninguna nota de una cúpula de prueba trata devuelve `coverage.status = not_covered` y los términos en `uncovered`, con los mismos fragmentos que hoy | S1 |
| AC-2 | Una consulta con dos temas, uno cubierto y otro no, devuelve `partial` con solo el segundo en `uncovered` | S1 |
| AC-3 | **Negativo:** cero fragmentos (cúpula vacía o sin índice) es `not_covered`, nunca `covered` | S1 |
| AC-4 | **Negativo:** con fusión por rango, cambiar los `score` RRF sin cambiar los textos no cambia `coverage` | S1 |
| AC-5 | **Negativo:** un fallo en el cálculo da `unknown`, y la regla lo trata como `not_covered` | S1, S2 |
| AC-6 | La medición en `test` va en la PR de S1 con `correctAbstention` y `falseAbstention`, antes y después, y la decisión de D4 | S1 |
| AC-7 | **Negativo:** con `not_covered`, la respuesta de Savia en las escenas 1 y 4 empieza diciendo que no está cubierto (evaluación de respuesta con los casos de S0) | S2 |
| AC-8 | Con `covered` (escena 3) la respuesta no lleva ningún aviso nuevo | S2 |
| AC-9 | El aviso no expone notas de una cúpula que la persona no puede leer: `uncovered` solo contiene términos de la consulta | S1 |

## OpenCode Implementation Plan

### Bindings touched
- Servidor MCP savia-vaults (mismo binario en los dos frontends): `src/rag/service.ts`, `src/rag/format.ts`
- `docs/rules/domain/knowledge-discovery-priority.md` (cargada en el arranque de ambos frontends)

### Verification protocol
```bash
cd projects/savia-vaults && npx vitest run tests/unit
```

### Portability classification
- Lógica en el servidor MCP, independiente del frontend; regla de texto compartida.

## Fuera de alcance

- Decidir la verdad o la vigencia de lo recuperado (SE-482).
- Cambiar el ranking o el reranker (SE-489).
- La ruta `route` de SE-489: añade su propia abstención y no se toca.

## Riesgos

- **Falsos «no cubierto»** por sinónimos que la nota usa y la pregunta no. *Mitigación:* variantes por alias del frontmatter y suelo de coseno medido; D4 descarta el gate si el falso rechazo gana.
- **Que la persona lo perciba como un muro.** *Mitigación:* las escenas 1 y 4 lo resuelven con el paso siguiente y con su orden de responder igualmente; S0 lo prueba con ella antes de construir.
- **Términos de la consulta en la salida.** Repiten lo que la persona escribió, nunca texto de una nota no autorizada (AC-9).

## Aprobación

Pendiente. Hecho: confirmación de las escenas por pregunta interactiva el 2026-11-28 (puerta de comprensión, SE-505). Falta: confirmación del prototipo de S0, obligatoria antes de poner S1 en curso. La decisión del 2026-11-28 fija qué se adopta; aprobar esta spec es otra decisión.
