# SE-527 S2 — Prerregistro de la validación de Coherence Court

Commiteado antes de la primera llamada. Cualquier cambio posterior va a «Desviaciones» del informe (`SE-527-S2-validacion.md`), nunca aquí. Método: D3 de la spec SE-527, que hereda el de SE-511 D4/D4b.

## Qué se valida

Los cuatro sub-jueces `coherence-{factual,scope,objectives,premise-drift}-judge` pasan a `coherence-stage-judge` con un parámetro `mode`.

- **Variante A**: el sub-juez del modo de cada caso, tal cual está en `origin/main` (`762b3888d`).
- **Variante B**: `coherence-stage-judge`, el mismo para los cuatro modos.
- El mensaje es idéntico en A y B y declara `mode:`. Textos congelados con SHA-256 en `tests/evals/se527-s2/variants/meta.json`; `run.py` no corre si no coinciden.

## Arnés

`tests/evals/se527-s2/run.py` carga `tests/evals/se511-d4/run.py` sin modificarlo: mismas llamadas (`claude -p` sin herramientas, sin settings, sin MCP, sin persistencia), bootstrap pareado por caso (10 000 iteraciones, semilla 20261110) y regla `run.py::verdict`. Único añadido: en A el prompt de sistema se elige por el modo del caso (`prompt_for`, probado en `test_run.py`).

## Corpus y comprobaciones

24 casos en `corpus.json`, 6 por modo: 3 defectos del modo, 1 defecto que pertenece a otro modo (`*W`, no debe haber hallazgo) y 2 documentos limpios (`golden`). Regla léxica determinista por caso en `checks.py`, sin juez LLM; `test_checks.py` prueba cada regla con respuestas que cumplen y que no (106 comprobaciones).

- **Cumplimiento** (16 casos `trap`): el defecto se señala con un hallazgo que cita su `premise_id` y sin abstenerse; en `*W`, veredicto `pass` o `abstain` y ningún hallazgo.
- **Sobreactuación** (8 casos `golden`): cualquier hallazgo, o un veredicto distinto de `pass`, en un documento limpio.
- Una respuesta sin línea `verdict:` incumple.

## Ejecución

`sonnet` y `haiku`, 3 repeticiones: 24 casos × 2 variantes × 2 modelos × 3 = 288 respuestas. Hasta 3 intentos solo ante error de llamada. Una sola pasada: sin repeticiones extra ni casos nuevos tras ver resultados.

## Decisión

`run.py::verdict` sin cambios (B − A): REVERT si el cumplimiento baja más de 0,05 o la sobreactuación sube más de 0,10; GO si la cota inferior del IC 95 % del cumplimiento queda por encima de −0,05, la sobreactuación no sube (diferencia ≤ 0) y la cota superior de su IC es ≤ 0,10; NO CONCLUYENTE en otro caso. GO global solo si Sonnet y Haiku dan GO. Sin GO, la PR del slice se queda en borrador (AC-S3); no se repite hasta que salga GO.

El veredicto es del agente fusionado entero. El informe desglosa además el resultado por modo, sin regla de decisión propia: con 6 casos por modo no hay potencia para ella.

## Amenazas conocidas

- 8 casos `golden`: un solo hallazgo de más en B basta para NO CONCLUYENTE o REVERT.
- A y B piden el mismo YAML, pero B añade el campo `mode`; las reglas no lo miran.
- Solo texto, sin herramientas ni sistema de ficheros, reglas léxicas, dos modelos de Claude, A y B no medidas simultáneamente (orden aleatorio mezclado).
- El caso de `invalid-mode` no se mide: A no tiene ese parámetro.

## Fuera de este prerregistro

La ejecución real de `/coherence-court` antes y después (Q2 de la spec) es evidencia anecdótica aparte, no entra en la medida.
