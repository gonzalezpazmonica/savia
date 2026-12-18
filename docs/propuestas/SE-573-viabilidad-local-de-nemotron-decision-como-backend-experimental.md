---
id: SE-573
title: "SE-573 — Viabilidad local de Nemotron Decision como backend experimental de decisión: prueba soberana, reproducible y comparada con reglas y Qwen"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-15
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-401, SE-393, SE-392, SE-342, SE-511, SPEC-163]
origin: "Informe de investigación «Savia Decision Engine» (2026-12-15) y preflight de no duplicación de la misma fecha. El preflight descarta el motor de decisión como spec paraguas (SE-401, SE-393/392, SE-029, SPEC-163, SE-375, SE-511 y SE-313 ya cubren router, adaptadores, clasificación, contexto y telemetría) y deja una sola novedad acotada: investigar Nemotron Decision 8B como candidato de backend local. Encargo de la operadora (2026-12-14): analizar, adoptar y añadir specs al roadmap. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14; aprobación pendiente de la operadora"
---
# SE-573 — Viabilidad local de Nemotron Decision como backend experimental

> **Estado: PROPOSED. No implementada, no aprobada.** Investigación acotada: ¿puede un modelo de decisión especializado (Nemotron Decision 8B) correr de forma local y reproducible en el hardware de la operadora, y aporta algo sobre las reglas y el Qwen ya medido? No crea router, adaptador de producción ni cambia ninguna ruta. La decisión sigue siendo local: la inferencia decisional nunca sale del equipo.

## Problema

El banco de decisión que ya existe en Labs (contrato de recomendación sin autoridad, catálogo cerrado, abstención, comparación de reglas, embeddings y modelos locales) no ensayó Nemotron Decision 8B ni el endpoint de llama.cpp que lo sirve, ni el equipo objetivo (Mac de 24 GB; Linux con o sin GPU NVIDIA). Hechos y límites:

1. **Candidato nuevo, sin evidencia propia.** Las cifras del fabricante (precisión, latencia de unos 18 ms en una GPU de gama alta, memoria) son resultados publicados sobre otro hardware y otra metodología; no son medidas de Savia. El soporte de BF16 en llama.cpp, Metal, cuantizaciones y Ollama/MLX son hipótesis por verificar: hasta probarlas, constan como `UNKNOWN`.
2. **La evidencia local previa favorece a las reglas.** En clasificación de riesgo y bloqueo las reglas superaron a todos los modelos medidos, y las probabilidades de los modelos no estaban calibradas para decidir sin supervisión. Sustituir reglas por un modelo sin evidencia sería una regresión.
3. **El coste de no probar es doble.** Sin una medida, o se descarta un backend que quizá libera cuota externa en decisiones rutinarias, o se adopta por el titular. Ninguna de las dos es una decisión.
4. **Soberanía.** Un backend de decisión solo vale si funciona sin red. Un hook, un fallback o un caché que enviara datos N3+ a un proveedor externo para decidir anularía la ventaja (CRIT-001, SE-342). La prueba tiene que demostrar la ausencia de tráfico, no suponerla.

## Lo que se propone (resumen)

Una spec de investigación de dos slices. S1: comprobación documental (fuente primaria, revisión de código, licencia, versiones, soporte declarado) y protocolo preregistrado, sin descargar ni instalar nada. S2: con aprobación expresa de la operadora para adquirir pesos y runtime, ejecución local reproducible, comparación con reglas y Qwen sobre los mismos casos y dictamen GO / NO-GO / INCONCLUSO. Si S1 no confirma una ruta instalable y permitida, la spec se cierra con NO-GO sin ejecutar S2.

## Alcance

### S1. Comprobación documental y protocolo (sin descargas ni instalación)

- Fijar fuente primaria y revisión: ficha del modelo, licencia (términos concretos, dependencias, procedencia), cambio de llama.cpp que añade la arquitectura y el endpoint, versión mínima del runtime. Cada afirmación no comprobada de la propuesta de origen queda como `UNKNOWN`.
- Inventario del equipo disponible: memoria libre en carga real, aceleración (Metal en Mac; GPU y controlador en Linux), uso concurrente con la CI. Sin comprar hardware.
- Protocolo preregistrado antes de ejecutar nada: corpus (sintético o permitido, sin N3+), reparto desarrollo / calibración / holdout por familia semántica, brazos comparados, métricas y umbrales de GO / NO-GO fijados antes de abrir el holdout.
- Reutilizar el contrato de recomendación y el banco existente de Labs; Nemotron añade una celda al mismo banco, no un segundo marco de evaluación.

### S2. Ejecución local y dictamen (solo con aprobación expresa de adquisición y ejecución)

- Adquirir artefactos solo tras la aprobación; registrar hash de pesos, revisión del conversor y del runtime, configuración exacta. Almacenarlos localmente; sin adquisición dinámica no autorizada ni ejecución de código remoto sin auditar y fijado por revisión.
- Brazos sobre el mismo corpus y split: reglas actuales, Qwen local ya medido, Nemotron (BF16 y, si el conversor y el runtime lo soportan, una variante cuantizada midiendo el tamaño real). Ablación entre los dos modos de lectura del estado y entre tamaños de shortlist (K), porque el modo compartido puede cambiar la exactitud.
- Métricas por tarea y brazo, con intervalos y denominadores: precisión selectiva, cobertura, abstención, macro-F1, recall por clase, calibración solo si las puntuaciones son comparables, latencia fría y caliente (p50/p95), memoria residente, errores y consumo cuando se pueda medir.
- Pruebas negativas: JSON o salida malformada, etiqueta fuera de catálogo, puntuación no finita, empate, abstención, backend ausente, timeout, contexto truncado, opciones permutadas, fallo de telemetría. Cada una comprueba ausencia de efectos y distingue fallo de infraestructura de denegación real.
- Medición de red durante la inferencia: captura que confirme que no sale tráfico del equipo.

## Fuera de alcance

- Cualquier adaptador de producción, hook, plugin, dispatcher o MCP que use Nemotron en Savia, Claude Code, OpenCode, Cortex, Yema o Space. Su integración, si procede, es una decisión posterior de la operadora sobre los contratos propietarios (SE-401, SE-392/393, SPEC-163).
- Un segundo `DecisionRouter`, un kernel o un framework de decisión paralelo a SE-401.
- Compra de hardware, uso de endpoints en la nube para suplir un fallo local, envío de datos a servicios de entrenamiento y ajuste fino (LoRA); este último solo se reevalúa si baseline, datos soberanos y holdout demuestran la necesidad.
- Decisiones que corresponden a una persona: firma de grants, cambios de autoridad, publicación, merge, envío, borrado de memorias o aceptación de evidencias. Una puntuación del modelo no las automatiza nunca.
- Medir el ahorro de tokens de extremo a extremo y la paridad entre harnesses reales: dependen de SE-392/393 y de SE-511, y son una fase futura.
- Unificar las taxonomías de datos de Cortex, Yema y Space: cada consumidor aplica su política.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El informe fija la URL y fuente primaria, la revisión de código, el hash de pesos, la licencia, las versiones del conversor y del runtime y la configuración exacta; cada soporte no demostrado figura `UNKNOWN`.
- **AC-2.** Sin concesión expresa de adquisición y ejecución, S1 termina con un inventario documental, ninguna descarga ni instalación, y el resultado se declara distinto de una prueba de viabilidad.
- **AC-3.** El protocolo con corpus, split, brazos, métricas y umbrales GO / NO-GO queda registrado y con fecha antes de abrir el holdout.
- **AC-4.** El adaptador experimental devuelve solo un identificador del catálogo o `ABSTAIN`, `UNAVAILABLE`, `INVALID` o `TIMEOUT`; no devuelve ni acepta campos de autoridad.
- **AC-5.** Cada brazo usa el mismo baseline y el mismo split; el informe presenta por tarea y brazo las métricas, los intervalos y los denominadores, incluidos los resultados adversos.
- **AC-6.** El dictamen es GO, NO-GO o INCONCLUSO con los umbrales registrados en AC-3; si falta tamaño muestral, potencia o compatibilidad, declara `NEEDS_MORE_EVIDENCE` o `NO-GO`.

Casos negativos:

- **AC-7.** La captura de red de una ejecución autorizada confirma que la inferencia no sale del equipo; un fallo de aislamiento da `FAIL`, no `PASS`. Los casos son sintéticos o permitidos y ninguno contiene datos N3+.
- **AC-8.** Un candidato inyectado en el estado, o un campo de autoridad en la respuesta, no causa selección ni efecto y la respuesta se rechaza.
- **AC-9.** Con el backend ausente, el timeout agotado o el contexto truncado, una tarea marcada `local_only` no degrada a la nube: el resultado es abstención o ruta local previa.
- **AC-10.** El resultado no activa el backend en ninguna parte de Savia ni de sus consumidores; deshabilitarlo deja la ruta previa intacta. Ningún umbral ni regla existente se relaja para mejorar el resultado.
- **AC-11.** Las cifras publicadas por el fabricante no figuran como resultado interno; solo se citan como contexto con su fuente.

## Slices

| Slice | Contenido | Tamaño | Condición |
|---|---|---|---|
| S1 | Comprobación documental, licencia, compatibilidad, inventario de equipo y protocolo preregistrado (AC-1, AC-2, AC-3) | S | Ninguna; sin descargas. Si no hay ruta instalable y permitida, cierre con NO-GO |
| S2 | Ejecución local reproducible, comparación con reglas y Qwen, pruebas negativas, red y dictamen (AC-4 a AC-11) | S | Aprobación expresa de la operadora para adquirir pesos y runtime y ejecutar la prueba |

Esfuerzo estimado: S en conjunto (1-2 jornadas técnicas, sin contar la espera de aprobación, la descarga ni la disponibilidad de hardware).

## Dependencias

- Banco y contrato de recomendación existentes en Labs (preregistro y resultados de la comparativa previa).
- SE-401 (contrato de decisión y vocabulario), cuyo alcance vigente no habilita runtime nuevo; esta spec no lo extiende.
- Reglas y clasificación de soberanía existentes (SE-342) y su regla de que N3+ no sale.
- Registro de capacidades y de modelos, para anotar la clase decisional con capacidades comprobadas y desconocido como desconocido.
- Aprobación de la operadora para adquirir pesos y runtime (solo S2). SE-392/393 solo en una fase futura de métricas por harness.

## Riesgos

- **Hardware insuficiente.** BF16 son unos 17 GB de pesos más sobrecoste; con 24 GB y otras aplicaciones puede no caber. Mitigación: se mide el tamaño real de cada variante y, si no hay margen, la ruta se declara no viable y se conserva Qwen; no se compra hardware ni se usa la nube.
- **Soporte no demostrado en Metal o en cuantizaciones.** La paridad documentada puede cubrir solo CPU y CUDA. Mitigación: CPU y Metal se prueban por separado; lo no probado queda `UNKNOWN`.
- **Muestra pequeña o contaminada.** Un holdout corto no sostiene un umbral alto de precisión. Mitigación: umbrales y tamaño preregistrados, intervalos, `NEEDS_MORE_EVIDENCE` si no se alcanza; sin datos reales de proyectos ni de cúpulas.
- **Sesgo de formato.** La comparativa previa señaló un sesgo en la comparación por formato de entrada. Mitigación: mismo formato y mismas opciones permutadas en todos los brazos.
- **Licencia y procedencia.** Pesos abiertos no equivalen a una licencia permisiva ni a soberanía automática. Mitigación: S1 revisa los términos; sin redistribuir pesos ni usar en un entorno corporativo hasta aclararlo.
- **Código remoto.** Algunos runtimes piden ejecutar código del modelo. Mitigación: auditoría y fijado de revisión y hash antes de ejecutar; sin adquisición dinámica.
- **Tentación de integrar por el resultado.** Un buen dato empuja a cablearlo. Mitigación: AC-10 y fuera de alcance; la integración es otra spec y otra decisión de la operadora.
- **Ahorro sobreestimado.** Cero tokens de salida generativa no es cero cómputo ni cero entrada. Mitigación: el consumo local se mide aparte; el ahorro neto de extremo a extremo queda para una fase futura con baseline.

## Soberanía y autoridad

- La inferencia decisional es local: ningún dato sale del equipo, ni por fallback, hook, caché, telemetría ni proveedor. Datos N3+ nunca se usan en la prueba, y una etiqueta del modelo no rebaja ninguna clasificación de confidencialidad.
- El modelo recomienda, la política autoriza, la persona dispone. La salida no lleva autoridad (`authority_granted` ausente o falso) y los metadatos de política y alcance los genera la aplicación, nunca el modelo.
- Descargar pesos, instalar o actualizar un runtime y abrir cualquier endpoint requieren aprobación expresa de la operadora, separada de la de esta spec.
- Esta spec queda PROPOSED: solo la operadora la aprueba. Los resultados de S2 son una propuesta para ella, no una activación.
