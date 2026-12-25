<!-- @generated/managed by scripts/spec-lifecycle.sh — append-only -->
<!-- Most recent entries at the top. Format: ## YYYY-MM-DD SPEC-ID STATUS -->
# Specs Lifecycle Log

> Conceptual history of specs in docs/propuestas/. Append-only.
> Each entry: date, spec ID, status transition, optional rationale.
> Ref: SE-222 S1 OKF Adoptable Patterns (log.md convention).

## 2026-12-24 SE-576 APPROVED

Aprobada solo para S1 tras confirmar la operadora las escenas, D2 = N1 y el prototipo («Sí, construirlo», preguntas interactivas). S1: proponer, preguntar, guardar solo con el sí recogido por el harness y «¿qué recuerdas?», apagado de fábrica y sin hooks registrados. «Recuerda que…», que quedaba fuera por la regla de parada, entra por decisión posterior de la operadora el mismo día: solo abre la pregunta. S2 a S5 sin aprobar.

## 2026-12-24 SE-576 PROPOSED

Cortex como memoria de Savia: inventario comprobado, reparto y precedencia, camino de un recuerdo con aprobación desde el móvil sin aceptación por MCP, niveles de datos y slices, con Claude Code como caso principal. Spec, sonda y prototipo, sin código de producto; D2 tomada, resto pendiente, prototipo sin confirmar.

## 2026-12-18 SE-312 PROPOSED

Registro mecánico de la reconciliación SE-308/SE-312 (rescate de la PR #1771), sin cambio de estado. El informe propone IMPLEMENTED con resto; la decisión es de la operadora. Evidencia: docs/evidence/sonora/se308-se312-reconciliacion.md; PR #951.

## 2026-12-18 SE-308 PROPOSED

Registro mecánico de la reconciliación SE-308/SE-312 (rescate de la PR #1771), sin cambio de estado. El informe propone IMPLEMENTED con resto; la decisión es de la operadora. Evidencia: docs/evidence/sonora/se308-se312-reconciliacion.md.

## 2026-12-15 SE-573 PROPOSED

Única novedad adoptable del informe Decision Engine (el resto duplica SE-401, SE-392/393, SPEC-163, SE-511). Dos slices; S2 exige aprobación de adquisición. Inferencia local, sin integración. Sin implementar.

## 2026-12-15 SE-572 PROPOSED

Delta derivado del informe GEO y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-15 SE-571 PROPOSED

Adoptada desde el informe de Archify/EDVC y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-15 SE-570 PROPOSED

Adoptada desde el informe de OpenWorker y el preflight de Codex completado con main (2026-12-14). Sin implementar.

## 2026-12-15 SE-569 PROPOSED

Adoptada desde el informe de Sonora y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-15 SE-568 PROPOSED

Adoptada desde el informe de Sonora y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-15 SE-567 PROPOSED

Delta derivado del informe de Sonora y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-15 SE-566 PROPOSED

Adoptada desde el informe de Sonora y el preflight de Codex (2026-12-14). Sin implementar.

## 2026-12-14 SE-565 PROPOSED

Adoptada por la operadora el 2026-12-14 desde el informe SARA y el inventario de SE-439. Sin implementar.

## 2026-12-14 SE-564 PROPOSED

Adoptada por la operadora el 2026-12-14 como pieza condicionada a SE-563. Sin implementar.

## 2026-12-14 SE-563 PROPOSED

Adoptada por la operadora el 2026-12-14 desde el informe SAT y el preflight. Sin implementar.

## 2026-12-11 SE-562 PROPOSED

Relevo de orquestación (cadenas, relevo, vigía de Pulse, protocolo nocturno) generalizado como capacidad pública, configurable por operador, por decisión de la operadora el 2026-12-11. Sin implementar; el fusionador local queda fuera a propósito.

## 2026-12-09 SE-560 APPROVED

SE-560 aprobada por la operadora el 2026-12-09 (pregunta interactiva a la orquestadora).

## 2026-12-09 SE-559 APPROVED

Aprobada por la operadora el 2026-12-09 (decisión por pregunta interactiva a la orquestadora). Alcance S0: medición de latencia y mapa de fallos; máximo 3 tests nuevos.

## 2026-12-09 SE-557 APPROVED

Aprobada por la operadora el 2026-12-09 por pregunta interactiva a la orquestadora.

## 2026-12-09 SE-556 APPROVED

Aprobada por la operadora el 2026-12-09 por pregunta interactiva a la orquestadora.

## 2026-12-08 SE-561 PROPOSED

Modo sombra para gates nuevos adoptado por la operadora el 2026-12-08. Sin implementar; escenas sin confirmar.

## 2026-12-08 SE-560 PROPOSED

Golden set de revisoras adoptado por la operadora el 2026-12-08 a partir del método de evaluación con conjunto congelado. Sin implementar.

## 2026-12-07 SE-559 PROPOSED

Latencia real de detección de Pulse con agregados de sus registros y mapeo de la matriz de fallos contra tests de SE-498 y SE-518, máximo 3 tests nuevos. No reabre SE-493 ni SE-513, sin escucha de red. Slice de S23. Sin implementar.

## 2026-12-07 SE-558 PROPOSED

Cuatro correcciones verificadas en HEAD: clave layer duplicada en tres skills, deduplicación por huella y no solo por CWE, coincidencia escáner-LLM no es corroboración, herramienta ausente distinta de sin hallazgos. Slice de S27. Sin implementar.

## 2026-12-07 SE-557 PROPOSED

Coste desconocido nunca cuenta como cero y cada cifra lleva su procedencia, sobre scripts/csc-cadenas.py; experimento prerregistrado en Labs con decisión hacia 2026-12-16. Slice de S26. Sin implementar.

## 2026-12-07 SE-556 PROPOSED

Medición reproducible y informe sobre datos reales de GitHub y del registro local de fusiones; sin código de producto. Alimenta la sesión Fusiones sin cuello de botella, la delegación (#1787) y SE-488. Sin implementar.

## 2026-12-03 SE-555 PROPOSED

Aviso temprano de espacio e inodos en arranque y doctor, y limpieza de copias de trabajo de la orquestación con barrido confirmado. Complementa la PR 1712 sin duplicarla. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-554 PROPOSED

Una fuente canónica y un manifiesto fino por cliente en vez de copias; hoy skills y comandos de .opencode son enlaces y solo los agentes son copias generadas. Declara lo que no se sabe. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-553 PROPOSED

La concesión diaria de cúpula solo está protegida por reglas deny de la configuración del operador: instalador y perfil las proponen con aprobación, un chequeo las verifica y el doctor avisa. Límite declarado. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-552 PROPOSED

Precondición del estudio de ejecución verificable: auditor sin red de recibos y registro de revisiones (no toca merge-sprint.sh) y diseño del estudio de correcciones posteriores. Núcleo de gobernanza: decide el operador. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-551 PROPOSED

Un test cambiado se ejecuta siempre; inventario de suites con dueño y paso de CI; control que falla si una suite de autoridad no corre en PR; paso explícito para workflow-hmac-check. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-550 PROPOSED

Promover el piloto de la PR #1781: faltan FULL real y caso rojo con fijos dividido; transición en tres pasos sin dejar la cola sin informar y reversión. Cambiar el check obligatorio lo decide el operador. Sin implementar; escenas sin confirmar.

## 2026-12-03 SE-549 PROPOSED

Lista blanca de formas de invocar intérpretes en el gate de shell: lo que el analizador entiende por completo pasa; cualquier otra invocación pregunta y en autónomo deniega. Nace de la revisión r2 de la PR #1782 (cuatro vías de la lista negra). Sin implementar; escenas y prototipo S0 sin confirmar.

## 2026-12-02 SE-548 PROPOSED

Extiende SE-488: Yema aprueba contratos con el recibo de fusión de SE-488 (tipo yema-contrato) sin formato nuevo. Propio de Yema: huella completa, sustituye atómico, puerta.activo() y C-0009/C-0010; las precondiciones van antes de consumir. Núcleo de autoridad: TDD cruzado y PR que fusiona ella. Sigue PROPOSED.

## 2026-12-01 SE-547 PROPOSED

La decisión sobre una acción del gemelo de Soul lleva el hash de lo que la persona vio y, si no casa, 409 sin efectos (patrón de aprobación del entorno de Space). Ids de acción que no se repiten tras reiniciar un gemelo ilegible, que es la causa reproducida con test en rojo. Solo spec.

## 2026-12-01 SE-546 PROPOSED

Firma de notas de Vaults persistida en un recibo con el formato de Savia Files (dominio versionado, `keyId`, registro con rotación), recibo que dice si la escritura quedó en git y `verify` con resultado tipado y fallo cerrado. Defecto reproducido con test en rojo y con la CLI real. Solo spec.

## 2026-11-28 SE-544 PROPOSED

Identidad de agentes con prueba (sobres firmados por identidad y verificados al leer, roles con autoridad solo del padre registrado) e integridad del servidor de las cúpulas (instalación fuera del workspace, arranque verificado, recompilar y comparar desde origin/main), con las pruebas de suplantación y de dist alterado como regresión. Solo spec.

## 2026-11-28 SE-543 PROPOSED

Extensión de SE-466: avisos de dependencias ordenados por KEV (CISA) y EPSS (FIRST) con volcados completos cruzados en local, y vigía diaria por instalación con `pulse dependencias` que avisa en `pulse inbox` solo de lo nuevo en KEV o alto. Solo spec.

## 2026-11-28 SE-542 PROPOSED

Egreso controlado: sandbox de red con lista estricta para los trabajadores, guard de salida en Bash y OpenCode, ramas, commits y PR sin contenido N2+, y las 10 pruebas del mapa de amenazas como regresión. Solo spec.

## 2026-11-28 SE-541 PROPOSED

Gate de «no cubierto»: vault_rag señala la cobertura de cada consulta y Savia dice qué no está cubierto en vez de responder con parecidos. Escenas confirmadas por la operadora el 2026-11-28; prototipo de S0 pendiente. Solo spec.

## 2026-11-28 SE-540 PROPOSED

El TDD gate pasa de «existe un test» a «un test falló antes y la suite pasa después», con escrituras por Bash, cierre en Stop e interruptor de la persona. Solo spec: el hook no cambia.

## 2026-11-26 SE-539 APPROVED

Aprobada por la operadora el 2026-11-26 por pregunta interactiva, junto con las otras dos specs del día.

## 2026-11-26 SE-539 PROPOSED

Guías web modernas de GoogleChrome para el agente de front: copia fija solo de texto, con referencias reescritas a rutas locales y búsqueda local, sin npx. Solo spec.

## 2026-11-26 SE-538 APPROVED

Aprobada por la operadora el 2026-11-26 por pregunta interactiva, junto con las otras dos specs del día y la confirmación del prototipo.

## 2026-11-26 SE-538 PROPOSED

Avatar 2D elegible y desactivable en Sonora, con boca por amplitud del audio reproducido. Prototipo navegable como S0; solo spec.

## 2026-11-26 SE-537 APPROVED

Aprobada por la operadora el 2026-11-26 por pregunta interactiva, junto con las otras dos specs del día y la confirmación del prototipo.

## 2026-11-26 SE-537 PROPOSED

Sonora conversa con la sesión de Claude de Savia: pulsar para hablar, Whisper y Kokoro locales, callar la voz distinto de cancelar. Sustituye a SE-310. Escenas confirmadas; solo spec.

## 2026-11-23 SE-536 PROPOSED

Retirada del ranking de skills y de la realimentación automática de memoria, en dos slices. Fallos reproducidos y ningún uso. Solo spec: ningún guion ni hook cambia.

## 2026-11-23 SE-497 APPROVED

Aprobación parcial de la operadora el 2026-11-23 por pregunta interactiva: solo S0 (firma humana con formato cerrado, sin inyección, registro válido), ampliado con el cierre provisional del fail-open de métricas y la idempotencia del registro. S1 a S7 siguen sin aprobar.

## 2026-11-22 SE-535 APPROVED

Aprobada por la operadora el 2026-11-22 por pregunta interactiva. Spec de retirada en tres slices: órdenes de marketplace sin implementación, integración externa sin uso y guion de experimentos de memoria sin consumidor. La puerta de entrada queda como diseño en reserva.

## 2026-11-22 SE-535 PROPOSED

Entrada de skills externas. Tras las dos decisiones de la operadora (retirar la integración externa y las órdenes de marketplace), la spec es de retirada en dos slices; el diseño de la puerta queda en reserva sin construir. Solo spec: ningún script ni orden cambia.

## 2026-11-21 SE-487 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1635.

## 2026-11-21 SE-485 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1637.

## 2026-11-21 SE-483 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1637.

## 2026-11-21 SE-481 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1637.

## 2026-11-21 SE-480 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1633.

## 2026-11-21 SE-471 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1633.

## 2026-11-21 SE-457 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1633.

## 2026-11-21 SE-456 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1638. Con resto: RESTO-456-a: reparar las cuatro aserciones de setup() (aserción real o borrado) y decidir si el detector se extiende a setup() con un caso que lo marque; contador 4 antes, 0 después. Registrar la respuesta de la operadora a D1 en la spec.

## 2026-11-21 SE-455 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1638. Con resto: RESTO-455-a (S): emergency-status.sh no debe morir si nvidia-smi falla (|| true en la línea de GPU) y test-sovereignty-auditor.bats debe simular un nvidia-smi que falle, con caso que falle antes y pase después. RESTO-455-b (decisión de la operadora): revisión legal D1 de las citas y retirada de las marcas de pendiente.

## 2026-11-21 SE-451 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1639.

## 2026-11-21 SE-445 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1639.

## 2026-11-21 SE-444 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1639.

## 2026-11-21 SE-442 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1639. Con resto: RESTO-442-a (S): enmendar AC5, Scorecard no corre en el PR (solo en main por push y semanal): «CodeQL en el PR; Scorecard en main». RESTO-442-b (S): enmendar AC9, hay tres pip install sin hash (evals-ci.yaml:60 y :62, templates/pr-agent-review.yml:96); registrarlos como excepción con motivo o fijarlos con hash. RESTO-442-c (decisión de la operadora): triaje de las alertas abiertas de code scanning (59 al corte: 1 crítica, 19 altas), cada una corregida o descartada con motivo.

## 2026-11-21 SE-404 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1638.

## 2026-11-21 SE-403 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1638. Con resto: RESTO-403-a: test «una ejecución limpia peor no reemplaza la frontera» (falla con la mutación better=True). RESTO-403-b: test de concurrencia que falle sin flock, o documentar que el cerrojo solo se verifica por lectura. Sin código de producto.

## 2026-11-21 SE-395 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1635. Con resto: Alcance recortado a F0-F3 (baseline, guidance, shadow, A/B, aislamiento V02). AC07-12 y AC16 se trasladan a SE-489. Slice propio que queda: AC16 (explain determinista) y enlazar el receipt al store de evidencia (AC15).

## 2026-11-21 SE-378 IMPLEMENTED

Graduada por aprobación de la operadora 2026-11-21, pregunta interactiva «12 + 5 con resto». Evidencia: PR #1635. Con resto: Resto de tres líneas: (1) comprobar «prioridades contradictorias» en validate o retirar ese requisito de los AC; (2) marcar ROADMAP-UNIFIED-20260827.md como histórico; (3) test o regla para «no volver de IMPLEMENTED».

## 2026-11-20 SE-472 RETIRED

Retirada el 2026-11-20 por decisión de la operadora (pregunta interactiva): el bucle nocturno SE-226 que gobernaba no lo llama nada; la noche real va por la cola y el reconciliador y SE-512 comprueba la autoridad en cada fusión. Código recuperable del historial de git.

## 2026-11-18 SE-469 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. Ejecutar los golden sets de los tribunales cuesta dinero de modelo y exige fijar el tope D1 y dónde se publica el informe D2, aún sin decidir; sin un incidente de tribunal que lo exija. Nada construido. SE-474, SE-477, SE-476 y SE-470 la citan como apoyo, y SE-468 le delega el criterio de salida de que la fixture saboteada dé findings (sin dueño mientras esté aparcada): dependencias por reconfirmar al retomarla. Retoma al fijar D1/D2.

## 2026-11-18 SE-467 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P2: el sesgo de idioma del auditor de tests está medido, pero la spec obliga a elegir entre cambiar el motor y renombrar 1483 tests (D1) y esa decisión no está tomada. Nada construido. Retoma al decidir D1; el trabajo de mutación de S03 sigue sin depender de ella.

## 2026-11-18 SE-463 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P2, riesgo L2: la reconciliación de llamadas contra guards queda detrás de las seis specs de seguridad que sí se construyen; además necesita S0 (identificador de llamada por frontend) y las decisiones D1-D3. Nada construido. Retoma tras esas seis; es la candidata natural a reemplazar a cualquiera que se retire.

## 2026-11-18 SE-458 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. Tope de PRs esperando revisión: la spec necesita decisiones D1-D3 de la operadora (tope, excepción P0, tope de lotes especiales) que no están tomadas. Sigue vigente la medición del 2026-10-23 (20 PRs de agente en borrador, una revisora), sin tope de PRs esperando revisión. Nada construido. Retoma tras fijar D1-D3.

## 2026-11-18 SE-454 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P2: los invariantes que fijaría ya se cumplen hoy (lo constata la propia spec, sin comprobación nueva en esta propuesta) y no hay incidente propio; el valor es solo de regresión. Nada construido. Retoma tras la primera regresión de un invariante o cuando entre código sensible nuevo (broker, lectura de cúpulas N3+).

## 2026-11-18 SE-452 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P3 y fase C: la propia spec la califica de prematura sin implementadores externos del contrato; no hay quien consuma la suite de conformidad. Nada construido. Retoma cuando exista un implementador externo.

## 2026-11-18 SE-450 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P2: S1 y S3 empiezan con una auditoría o prueba sin cambio de producto y no hay fallo de instalador o de procesos huérfanos medido pendiente; sin PR concreto que lo respalde hoy. Nada construido. Retoma con un fallo de instalación reproducible.

## 2026-11-18 SE-449 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. P2: la etiqueta de estado epistémico es opcional y sin etiqueta el tribunal no cambia, así que hoy no la consume nadie. Nada construido. Retoma cuando un tribunal o informe real necesite distinguir observado de inferido.

## 2026-11-18 SE-447 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. Fase E y P2: S1 solo mide y S2/S4 esperan a SE-439, que aún no ha cerrado F0; sin incidente medido de contexto desbordado. Nada construido. Retoma cuando SE-439 cierre F0 o aparezca una sesión larga que falle.

## 2026-11-18 SE-408 DEFERRED

2026-11-18 (propuesta de la orquestadora, pendiente de confirmar por la operadora): aparcada. Fase E y P2: ningún caso de uso móvil en curso que consuma la automatización, y la spec empieza por una sonda de viabilidad sin producto detrás. Nada construido. Retoma con un caso de uso concreto y la Fase E abierta.

## 2026-11-14 SE-534 DEFERRED

Renumerada desde SE-334 (había dos). Decisión de la operadora 2026-11-14: sin consumidor; no se cablea; revisar 2027-02-14 si hay errores repetidos (solo 27 fallos de despacho en 98 días). Registro necesario para el gate de planning-state; el estado lo confirma la orquestadora.

## 2026-11-14 SE-533 PROPOSED

Límites compartidos de delegación entre agentes, en seis slices en serie (S0 medición, S1 analizador, S2 permiso cerrado, S3 mediador en observación, S4 obligatorio con datos, S5 lanzadores). Solo spec: ningún guard, agente ni script se toca. Hallazgos verificados en main: el analizador da PASS a ciclo, autobucle y atajo (reproducido); su test está en skip y no corre en CI; seis agentes delegadores no declaran destinos; la variable de profundidad del guard no la escribe nadie. Sigue PROPOSED hasta que la operadora lo decida.

## 2026-11-14 SE-513 RETIRED

Retirada el 2026-11-14 por decisión de la operadora («conectar antes de construir»): nadie ha visto perderse un cambio de prioridad, la admisión y la cola SE-075 sobre la que se apoyaba no tenían consumidor. Código recuperable del historial de git.

## 2026-11-14 SE-493 RETIRED

Retirada el 2026-11-14 por decisión de la operadora («conectar antes de construir»): 132 fusiones en un mes sin ninguna de resultado incierto y ningún consumidor del libro; el contrato vivo es f5-state.sh. Código recuperable del historial de git.

## 2026-11-13 SE-532 APPROVED

Spec APROBADA por la operadora (pregunta interactiva, «Confirmo todo como está») con las escenas y las decisiones 6 a 9: S2 en tier 4 revisado por la persona y sin fusión en lote, presupuesto de contexto no obligatorio por ahora, el recorte de agentes (SE-527) usa la comprobación de retirada y texto del aviso de desajuste de S3 tal cual. Se formaliza al fusionar (SE-488).

## 2026-11-13 SE-532 PROPOSED

Catálogo de agentes con esquema, referencias comprobadas y retirada explícita, en tres slices (S1 esquema y referencias antes de SE-527; S2 retirada y protegidos después de SE-527; S3 deriva en Pulse después de SE-518). Solo spec: ningún agente, validador ni configuración se toca. No duplica SE-253: lo invoca. Sigue PROPOSED hasta que la operadora lo confirme en la PR. Hallazgo de tier: S2 sale tier 4 con `risk-tier.py` (se había pedido 3).

## 2026-11-13 SE-531 APPROVED

Spec APROBADA por la operadora (pregunta interactiva del 2026-11-13 hacia las 21:30, «Todas aprobadas con este mensaje»); registro de la orquestadora, no texto literal. Se formaliza al fusionar la PR (SE-488). Sin superficie humana (`human_surface: false`): no aplica la puerta de comprensión. S1 y S2 pueden empezar; S3 espera a S1, S2 y una semana de uso real.

## 2026-11-13 SE-531 PROPOSED

Ficha de harness ejecutable: cada programa de agente externo declara aislamiento, fiabilidad del código de salida, señal de cuota, informe de gasto, reanudación, limpieza de descendientes y vigilancia de llamadas; el validador falla si falta un campo. Incluye la supervisión del hijo: matar el grupo de procesos al vencer el tiempo (con medición previa de huérfanos), cortar la misma llamada fallida repetida, relanzar solo sin efectos y preguntar al programa tras un reinicio. Sustituye parches como el del código de salida de OpenCode. Tres slices (tier 2, 2-3 y 3). Solo spec. Entrada histórica: el estado vigente está en `SE-531-APPROVED.md`.

## 2026-11-13 SE-530 APPROVED

Spec APROBADA por la operadora (pregunta interactiva, «Confirmo todo como está») con las escenas y las decisiones 1 a 5: avisos tal cual, aprobación de pruebas propias por pregunta interactiva, una prueba propia del ejecutor no cuenta, trabajos sin PR solo verificables por la persona o una revisora distinta, y texto del aviso de falta de información. Falta la confirmación del prototipo (S0) antes de poner en curso S1. Se formaliza al fusionar (SE-488).

## 2026-11-13 SE-530 PROPOSED

Hecho verificado: un trabajo declarado por su ejecutor no es «terminado» hasta que lo confirma una comprobación independiente (pruebas que no escribió él, una revisora distinta o la persona). Tres estados (declarado, verificado, refutado) y tres slices: S1 mide y distingue desde el primer día (decisión de la operadora: aplicar desde ya, sin sombra), S2 regla en el recibo con fallo cerrado, S3 evento en Pulse tras SE-518. H9 se prerregistra en S1 antes de medir. Solo spec: ningún script, hook ni esquema se toca. Escenas pendientes de confirmar; sigue PROPOSED hasta que la operadora lo confirme en la PR.

## 2026-11-13 SE-529 PROPOSED

Spec de compactación: medir primero qué entregan PreCompact, PostCompact y SessionStart (origen compact) en Claude Code y OpenCode, y después extraer del transcript real, reinyectar acotado por proyecto y tope, guardar el resumen una sola vez y probar con cargas con la forma medida. Escenas y decisiones 10 a 12 confirmadas por la operadora el 2026-11-13 (registro de la orquestadora, sin enlace verificable); Q1, Q2 y Q3 resueltas. Sigue PROPOSED: falta aprobación verificable en la PR y la confirmación del prototipo de S0 (SE-505).

## 2026-11-13 SE-528 APPROVED

Spec APROBADA por la operadora (pregunta interactiva, «Confirmo todo como está») con las escenas y las decisiones Q4 a Q6, además de Q1 a Q3 ya decididas: recargar la página pide pegar la contraseña de nuevo en despliegues sin cookie (Q4), un acceso antiguo por un canal que ya no se admite lleva al formulario con una línea que dice por qué (Q5), y la propuesta llega por una rama nueva sin el historial de la anterior (Q6). Sustituye a la PR #1544. Falta la confirmación del prototipo (S0) antes de poner en curso cualquier slice. Se formaliza al fusionar (SE-488).

## 2026-11-13 SE-528 PROPOSED

Spec de tres arreglos de una auditoría interna de seguridad (web, puente y cúpulas), en cuatro slices: S1 a S3 independientes y S4 después de S2. El detalle operativo no se publica.

Decisiones de la operadora (2026-11-13, por pregunta interactiva; registro de la orquestadora, no texto literal): las tres, la recomendada. Q1 corte inmediato del canal de credenciales no admitido, 401 desde la entrega; Q2 arranque sin autenticación solo en bucle local; Q3 las sesiones web abiertas piden el token una vez. Sigue en PROPOSED: la aprobación es un comentario de la operadora en la PR.

## 2026-11-13 SE-527 APPROVED

Spec APROBADA por la operadora (pregunta interactiva del 2026-11-13 hacia las 21:30, «Todas aprobadas con este mensaje»); registro de la orquestadora, no texto literal. Se formaliza al fusionar la PR (SE-488). Sin superficie humana (`human_surface: false`). Los cuatro slices son tier 4: cada PR lleva revisión humana propia y los slices van en serie, S4 el último.

## 2026-11-13 SE-527 PROPOSED

Recorte de agentes sobrantes: 14 de 90 en cuatro slices (retirar sin uso, Coherence Court, digests, ayudantes de Court/tests/drift). Validación con el método de SE-511; ahorro de mantenimiento, no de contexto. Solo spec: ningún agente se toca. Sigue PROPOSED hasta que la operadora lo confirme en la PR #1543. Decisiones (respuestas por pregunta interactiva, registro de la orquestadora): Q1 alcance, luego acotado a S1-S4; Q2 S2 se hace ya, con una ejecución real de `/coherence-court`; Q3 (validación reducida de S5) superada: la operadora retira S5 entero porque los agentes por lenguaje son capacidad de reserva para proyectos de cliente y «sin uso en 90 días» no es señal válida para ellos. Los seis se quedan como están; neto −14 (90 → 76).

## 2026-11-13 SE-518 APPROVED

Spec APROBADA por la operadora (pregunta interactiva) con las doce decisiones confirmadas; en la revisión llevó D3 y D7 a la opción prudente: el modo inicial por defecto es «observar» (configurable por operador) y reanudar tras el freno solo por la CLI local o la aprobación formal, sin reanudación por chat. Se formaliza al fusionar (SE-488).

## 2026-11-12 SE-520 PROPOSED

Spec hija de SE-510: reglas de guarda escritas en markdown, evaluadas por un solo motor determinista dentro del despachador de SE-510. Idea aprobada por la operadora el 2026-11-12; escenas, prototipo S0 y preguntas Q1-Q2 pendientes.

## 2026-11-12 SE-519 PROPOSED

Idea aprobada por la operadora el 2026-11-12: calculadora determinista de CVSS 3.1/4.0 que use el agente pentester, severidad por precondiciones con prueba y búsqueda de variantes tras un parche. Hoy no existe calculadora; las skills llevan una tabla «simplificada» que no es CVSS.

## 2026-11-12 SE-518 PROPOSED

Pulse, el latido de la planta de trabajo: el antiguo bucle de reconciliación como componente público, determinista y por operador. Servicio de usuario (macOS launchd, Linux systemd --user), contratos con Soul (Pulse publica, Soul habla), clases de error, telemetría local, freno como ejecutor de SE-498 y volante que solo resta, instalaciones soberanas sin canal entre ellas. Escenas E1–E10 confirmadas (E3 y E8 modificadas después por D7 y D3, pendientes de reconfirmar en la revisión); prototipo S0 pendiente; doce decisiones registradas por la orquestadora como tomadas por el operador (D3 y D7 a comprobar en la revisión humana).

## 2026-11-11 SE-517 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-11) con condición: el motor de inferencia es opcional y lo elige cada persona; la suscripción de ChatGPT es una opción, nunca el valor por defecto (D9). La escena de elección y su prototipo S0b quedan pendientes de confirmar.

## 2026-11-10 SE-517 PROPOSED

Pregunta interactiva 2026-11-10 («Spec y prueba ya»): sustituir DeepSeek (pago por uso) por la suscripción de ChatGPT/Codex. Login por código de dispositivo en el espacio del motor, credencial solo allí, doctor sin revelar, sin respaldo silencioso, salida de red a hosts de OpenAI. Escenas pendientes de confirmación (SE-505); términos de OpenAI los confirma la operadora.

## 2026-11-10 SE-512 APPROVED

Aprobada por la operadora el 2026-11-10: «SE-512, el permiso nocturno de fusión aprobado.» Escenas y prototipo S0 confirmados el mismo día (PR #1516).

## 2026-11-10 SE-488 IMPLEMENTING

S1 (R1 artefacto + R2 recibo de merge sin red) en PR de agente; decisión de la operadora 2026-11-10

## 2026-11-09 SE-515 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-515 PROPOSED

Savia Viva R6, candidata C3. Cinco grados de garantía declarados; aplicabilidad por metadatos y no por similitud; fuerzas advisory, review_required y guarded; verificador externo al modelo por ruta. Sin almacén nuevo: campos en LP (SE-473) y enforcement estructurado en CRITERIO. Cada slice se aprueba por separado; S0 es solo lectura.

## 2026-11-09 SE-514 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-514 PROPOSED

Savia Viva R6, candidata C2. Vista única sobre las siete fuentes de peticiones a la persona más las preguntas de agentes; el silencio deja el trabajo en espera y no aprueba nada; cada petición dice qué, por qué, alternativa, coste de aplazar y caducidad. Escenas pendientes de confirmación (SE-505).

## 2026-11-09 SE-513 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-513 PROPOSED

Savia Viva R6, candidata C1. Cambios de prioridad de la persona persistidos y deduplicados en la cola de SE-075, con estados ADMITTED, APPLIED_TO_PLAN y UNKNOWN; promoción de señales por regla; llamada al resolvedor de SE-515 antes de admitir trabajo de riesgo. Escenas pendientes de confirmación (SE-505).

## 2026-11-09 SE-511 IMPLEMENTING

S1 en curso tras confirmar el prototipo S0; WIP temporal a 5 por decisión de la operadora.

2026-12-03, cierre de S1 sin cambio de estado: la operadora decidió «Liberar S1» por pregunta interactiva; la excepción de WIP del 2026-11-09 para S1 queda cerrada y, ante el recuento (6 IMPLEMENTING frente al límite 6), la operadora decidió por pregunta interactiva «Excepción para SE-511 S2»: la plaza pasa a S2 hasta cerrar AC-3, el límite sigue en 6 y no se para nada en curso. S1 se fusionó en e61d2958 (#1509); la tabla núcleo, gate y bajo demanda está en docs/evidence/SE-511-S1-medicion.md:18-36. En un clon limpio de origin/main 58922e73b, con HOME vacío y sin memoria externa, tests/test-se511-context-fixed.bats da 48/48, con los 7 tests de AC-4; el medidor --versioned da 3334 tokens, igual que .ci-baseline/context-fixed-tokens.count, y --hooks da 142. Desviación documentada, fuera de los AC de S1: D2 pedía el reloj fijado por variable y no se hizo (SE-511-S1-medicion.md:44). SE-511 sigue IMPLEMENTING: current_slice pasa a S2 (fusionada: #1515, #1527; pendiente AC-3, 6.273 > 5.000).

## 2026-11-09 SE-511 APPROVED

Aprobada con recorte condicionado: medición ya, recorte tras la validación D4 (EXP-509 sin resultados).

## 2026-11-09 SE-510 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-508 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-506 DEFERRED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). Aplazada: sin dependientes y depende de SE-449, sin implementar.

## 2026-11-09 SE-502 DEFERRED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). Aplazada hasta tener SE-493, SE-496 y SE-498 implementadas y la herramienta de modelado disponible.

## 2026-11-09 SE-498 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-496 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

Evidencia de la aprobación (2026-11-20): la operadora fusionó la PR #1497 (9c3284e98) que la registra. Código ya en main bajo este estado: F0 en #1528 (b9b7f5543) y F1 en #1617 (3ee954bdd). Sigue APPROVED y no IMPLEMENTING porque ese cambio superaría el límite de WIP (7 > 6); pasar a IMPLEMENTING es decisión pendiente de la operadora. Faltan AC-11 y F2.

## 2026-11-09 SE-493 APPROVED

Aprobada por la operadora (pregunta interactiva 2026-11-09, alcance «Savia Viva + tokens y efectos») tras confirmar escenas cuando la spec las exige.

## 2026-11-09 SE-475 SUPERSEDED

Absorbida por SE-510 D2: la clase FORMA o POLÍTICA es un campo del registro de bloqueos y un prefijo del mensaje, con la misma biblioteca bash y TS. Tocaban los mismos hooks y guards.

## 2026-11-09 SE-406 SUPERSEDED

Sustituida por SE-431 D3 y SE-430: los avisos urgentes y el Relay de Soul van por la app móvil de Space, como ya dice la cabecera de la propia spec. Sin dependientes.

## 2026-11-09 SE-394 SUPERSEDED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). Sin entregables propios ni dependientes; lo que quede va a SE-393 y SE-396.

## 2026-11-09 SE-390 SUPERSEDED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). La identidad y su documentación las gobiernan SE-483 y SE-484.

## 2026-11-09 SE-386 SUPERSEDED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). F5 pasa a SE-496; F1 y F2 en main (#1090); F3 y F4 se abandonan.

## 2026-11-09 SE-381 SUPERSEDED

La matriz de solo informe está en main (#1084). El gate de bloqueo que faltaba lo absorbe SE-468 (el gate de evals debe poder fallar). Sin dependientes.

## 2026-11-09 SE-377 SUPERSEDED

Decisión de la operadora, pregunta interactiva 2026-11-09 (podas). El gate de bloqueo pendiente pasa a SE-453 y SE-454; lo entregado (#1084) permanece.

## 2026-11-05 SE-512 PROPOSED

Petición de la operadora (2026-11-05): grant firmado una vez con alcance, ventana, tope y repos; fusiona tier 1/2 con doble APPROVE sobre la cabeza exacta, main en verde antes y después y STOP ante cualquier regresión. Modo nocturno sin avisos de permiso: lo que los dispararía va a pendientes de la mañana.

## 2026-11-04 SE-511 PROPOSED

Análisis Gentleman frente a Savia (2026-11-04). Bloque compacto generado de las fuentes, medición reproducible y objetivo de 5.000 tokens, validación con el método de EXP-509 (SE-509) y solo sale del texto lo que tiene gate por código.

## 2026-11-04 SE-510 PROPOSED

Análisis Gentleman frente a Savia (2026-11-04). Corpus de órdenes legítimas con los 4 bloqueos falsos reales y su par peligroso, registro de bloqueos y tasa FP, despachador SE-253 con fallo cerrado y paridad TS/bash, presupuesto por llamada en pared y CPU.

## 2026-11-04 SE-509 PROPOSED

Handoff SaviaVASS 2026-11-04 y enmienda de la operadora del mismo día: SE-509 pasa a ser el programa de deuda técnica de revisión de 1.360 artefactos de .claude/.opencode (agentes, skills, comandos, hooks, guards TS, reglas, perfiles), partido en SE-509a indexar (capa sobre SE-400 F1), b analizar (D1-D11, riesgo x uso), c organizar (ledger.d; borrado solo con decisión de la operadora), d planificar (lotes de 10, WIP 1, gate G20) y e estructura de prompts (Fases 0-2 con las decisiones de la operadora intactas: Fase 0 informativa con umbral de parada por lote, 7 etiquetas, BCP 14 solo en <constraints>). Base en df4c11782: 864 de 1.278 sin test (F1), 890 sin cambio sustantivo desde 2026-05-04, 0 con revisión humana registrada, 75 agentes duplicados entre frontends con cuerpo idéntico, 18 hooks con guard TS homónimo sin test de paridad.

**Enmienda — puerta de aprobación EXP-509**

La operadora: «Experimenta SE-509 antes de aprobar y adoptar. Lo haremos con datos empíricos.» SE-509 no pasa a APPROVED sin el resultado del experimento EXP-509 de Savia Labs (prerregistrado; variantes A actual, B SE-509e, C solo tono, D cinco etiquetas de appliedaihub; DeepSeek y Claude). Sustituye a la decisión 1 («Fase 0 informativa, no bloqueante»): la medición deja de ser fase de implementación. Nueva fuente en la tabla de evidencia: appliedaihub.org (blog comercial, opinión, sin evidencia verificable para sus cifras); su conjunto de 5 etiquetas se compara con el canónico y la elección queda al resultado del experimento. Sigue PROPOSED.

**Correcciones de la revisión independiente (PR #1481)**

Gate de SE-509d renombrado de G20 a G21: G20 ya es de SE-501 (APPROVED); `tests/test-se509-spec-coherence.bats` falla si otra spec usa el mismo id. WIP: el programa entero, SE-509e incluida, ocupa 1 PR activa; e no espera a a, pero no abre una segunda PR. Límite de 400 líneas contado en la fuente (`.opencode/agents`), con sub-lotes en la migración. Umbral de parada sobre todos los agentes del lote, con corpus propio previo, comparando la variante adoptada tras EXP-509 con A. `decision` solo cuenta si ya está en `origin/main`; bajar criticidad desde 3 exige `decision`; autor ≠ revisor por rol; fecha de paso del gate en su configuración. Archivar no exige `decision`; renombrados dentro del árbol exigen `replaced_by`. ACs del programa: 23 (CA-c5 y CA-d8 nuevos). Sigue PROPOSED.

**Enmienda — fuente Ramavat y ámbito por longitud**

Nueva fuente en la tabla de evidencia, aportada por la operadora: Manish Ramavat (dev.to, 2026-05-10), empírica débil (N=12, un modelo, prompts cortos de extracción; Δ −1,2 pp no significativo, +31 % de tokens con XML) y umbrales sin probar. Cambios: la estructura de etiquetas aplica solo por encima de un umbral de longitud/número de secciones fijado con los datos de EXP-509, no por opinión (las 60 líneas quedan como provisional sin validar; G21 regla 3 lee el umbral de la regla); el coste en tokens (Δ % frente a A) es métrica obligatoria; EXP-509 desglosa por longitud del prompt, como análisis exploratorio declarado si el prerregistro ya está cerrado. CA-2 y CA-4 lo exigen. Sigue PROPOSED.

## 2026-11-03 SE-508 PROPOSED

Hueco G8, rutas E01, E02 y E04 del inventario de rutas de efecto (02-11). PreToolUse con catálogo de clases, desconocida = ask, merge MCP = deny, WebFetch en observe primero. DUAL_BINDING. Confirmación de escenas pendiente (SE-505).

## 2026-11-03 SE-507 PROPOSED

Patrón de señal declarada (source, seq, ttl) y explicación de la derivación del informe Herdr (02-11). savia-runs.sh beat/finish, unknown sin latido vigente, hook opcional, lectura por el gemelo. Confirmación de escenas pendiente (SE-505).

## 2026-11-03 SE-506 PROPOSED

Línea A del informe de conocimiento y evidencia (02-11). Depende de SE-449 implementada; S0 piloto PA prerregistrado; S1 solo si el IC excluye 0. Verificador sin LLM: cita literal + localizador + revisión.

## 2026-11-03 SE-505 APPROVED

Spec aprobada por la operadora por pregunta interactiva («Puerta de comprensión obligatoria»); se formaliza al fusionar (SE-488). Origen: SE-490 construido y fusionado en verde sin ser lo pedido. Sección «Lo que he entendido» con escenas confirmadas, S0 de prototipo navegable y gate fail-closed en roadmap.sh validate.

## 2026-11-03 SE-504 APPROVED

Spec APROBADA por la operadora (pregunta interactiva, «Aprobada, empieza ya») con el prototipo como contrato visual; se formaliza al fusionar (SE-488). Arquitectura de información copiada de las apps de Claude y ChatGPT; el prototipo de cuatro destinos queda rechazado.

## 2026-11-03 SE-504 PROPOSED

Mandato de la operadora 2026-11-03: la app actual no es usable por humanos (32 fricciones, 10 bloqueantes). Conversación con streaming, adjuntos, voz y fuentes; tarjetas de acción con confirmación; visores md/pdf/imagen/tabla; contexto visible; Continuidad en la conversación; primera experiencia sin terminal; capturas permitidas por defecto; AC de usabilidad (3 personas no técnicas, SUS >= 80, UEQ-S, 2 referentes). S1 en una semana: conversación básica y visor md/pdf. Tier 4: decide la operadora D1-D3.

## 2026-11-03 SE-503 PROPOSED

Propuesta 2 del informe The Code. Contrato por proyecto, feature-map con negativos, el generador ejecuta antes de READY, evidencia ligada a commit con autoridad SE-444 e independencia SE-476. Casos: app Android de Space en dispositivo o emulador y CLI Soul.

## 2026-11-03 SE-502 PROPOSED

Propuesta 1 del informe The Code. Modelo acotado (2 ejecutores, 1 recurso) contra el código actual y contra SE-493/496/498; contraejemplos a tests BATS; sin herramienta BLOCKED, nunca PASS. Se prueba el modelo, no el software.

## 2026-11-03 SE-501 APPROVED

Spec APROBADA por la operadora (pregunta interactiva, «Aprobada, implementa»); se formaliza al fusionar (SE-488).

## 2026-11-03 SE-501 PROPOSED

Spec PROPOSED: derivados fuera de las PR; opción B recomendada, A comparada. Solo spec.

## 2026-11-03 SE-498 PROPOSED

STOP global y revocación entre ejecutores: plano de control con pause, revoke, quarantine, reconcile y resume sobre los cuatro STOP actuales, y una época de revocación que consultan SE-496 y SE-493 (hueco G4). Se aprueba al fusionar la PR (SE-488).

## 2026-11-03 SE-490 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-11-03). Se formaliza al fusionar la PR (SE-488). Incluye la enmienda AC-6b (#1458).

## 2026-11-03 SE-488 APPROVED

Aprobada por la operadora por pregunta interactiva el 2026-11-03 («Aprobada, a P0»); se formaliza al fusionar la PR (SE-488).

## 2026-11-02 SE-499 PROPOSED

Anclaje externo de cadenas de evidencia (hueco G5): punto de anclaje común, verificador que exige extender cada ancla y texto del límite mientras no lo haya. Se aprueba al fusionar la PR (SE-488).

## 2026-11-02 SE-493 PROPOSED

Effect Ledger y reconciliación de efectos ambiguos, desde el análisis de repos externos (SAVIA-RESEARCH-01, V1), contrastado con main.

## 2026-11-01 SE-497 PROPOSED

Deriva de conocimiento vinculado a código y aprendizaje sin autoautoridad (SAVIA-RESEARCH-04 y 05). Se aprueba al fusionar la PR, excepto S7 (cambio de SCL-006: las cifras dejan de conceder niveles de autonomía), que requiere aprobación expresa aparte de la operadora.

## 2026-11-01 SE-495 PROPOSED

Banco de tareas desde PRs (V3 del análisis de repos externos); patrón de Repo2RLEnv. Se aprueba al fusionar la PR (SE-488).

## 2026-11-01 SE-494 PROPOSED

Extiende SE-364: trazas savia.trace/v1, 10 fallos congelados como regresiones herméticas y gate en CI (SAVIA-RESEARCH-02, V2)

## 2026-11-03 SE-500 APPROVED

Aprobada por la operadora por pregunta interactiva el 2026-11-03 («Aprobada, lanza S1 y S2»); se formaliza al fusionar la PR (SE-488).

## 2026-11-03 SE-500 PROPOSED

Merge-sprint sin realineación manual: fragmentos de planificación, integración en línea con resolutor determinista y plan ordenado. Tier 4: la aprueba la operadora al fusionar la PR (SE-488).

## 2026-11-01 SE-492 PROPOSED

Sustituye las 9 inferencias de estado CONTRARIAS de la auditoría de 2026-10-30 por estado declarado y demanda del sistema. Se aprueba al fusionar la PR (SE-488).

## 2026-11-01 SE-496 PROPOSED

Ontología operativa gobernada: contrato de delegación firmado y kernel de autoridad fuera del modelo; el grafo sugiere, solo el kernel autoriza (SAVIA-RESEARCH-03, V4). Se aprueba al fusionar la PR (SE-488).

## 2026-11-01 SE-491 PROPOSED

Autorizaciones de publicación firmadas por la operadora en lugar de una línea editable por agentes (hallazgo de la PR #1444). Se aprueba al fusionar la PR (SE-488).

## 2026-10-31 SE-490 PROPOSED

Soul Continuidad v1, gemelo operativo prioritario para la operadora. Se aprueba al fusionar la PR (SE-488).

## 2026-10-30 SE-489 APPROVED

Aprobada por la operadora en el chat: construir, probar y medir

## 2026-10-30 SE-489 PROPOSED

De la investigación de recuperación adaptativa, contrastada con main

## 2026-10-30 SE-488 PROPOSED

Decisión de la operadora 2026-10-30 (Solo GitHub): aprobaciones por fusión de PR, verificadas sin red

## 2026-10-30 SE-487 APPROVED

## 2026-10-30 SE-485 APPROVED

Aprobada por la operadora 2026-10-30 (AskUserQuestion)

## 2026-10-30 SE-486 PROPOSED

F1 de SE-482 con respuestas de la operadora 2026-10-30

## 2026-10-30 SE-482 PROPOSED

Paraguas de la propuesta de contexto gobernado

## 2026-10-30 SE-481 APPROVED

Aprobada por la operadora 2026-10-30 (AskUserQuestion)

## 2026-10-30 SE-480 APPROVED

Aprobada por la operadora 2026-10-30 (AskUserQuestion)

## 2026-10-30 SE-484 APPROVED

Aprobada por la operadora 2026-10-30 (AskUserQuestion)

## 2026-10-30 SE-483 APPROVED

Aprobada por la operadora 2026-10-30 (AskUserQuestion)

## 2026-10-29 SE-479 PROPOSED

Alta desde la revisión de Anthropic Research (diseño en Savia Labs, privado): casos imposibles dentro del alcance en las baterías

## 2026-10-29 SE-477 PROPOSED

Alta desde la revisión de Anthropic Research (diseño en Savia Labs, privado): estadística mínima en las comparativas

## 2026-10-29 SE-476 PROPOSED

Alta desde la revisión de Anthropic Research (diseño en Savia Labs, privado): independencia de la verificación

## 2026-10-29 SE-475 PROPOSED

Alta desde la revisión de Anthropic Research (diseño en Savia Labs, privado): clase FORMA/POLÍTICA en los bloqueos de hook

## 2026-10-27 SE-474 PROPOSED

Alta: proveedor independiente opcional (decisión de la operadora 2026-10-27, sesgo correlacionado)

## 2026-10-27 SE-469 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-470 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-471 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-472 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-473 APPROVED

operadora, AskUserQuestion 2026-10-27 (alcance aprobado: solo S0 (medición; puede cerrar la spec))

## 2026-10-26 SE-468 APPROVED

operadora, chat 2026-10-26 («Aprobado SE-468»)

## 2026-10-26 SE-473 PROPOSED

Alta desde la síntesis de una tesis sobre arquitectura neuro-simbólica (diseño en el repo de investigación privado)

## 2026-10-26 SE-472 PROPOSED

Alta desde la síntesis de una tesis sobre calendario agéntico y sprint nocturno (diseño en el repo de investigación privado)

## 2026-10-26 SE-471 PROPOSED

Alta desde la síntesis de una tesis sobre calendario agéntico y sprint nocturno (diseño en el repo de investigación privado)

## 2026-10-26 SE-470 PROPOSED

Alta desde la síntesis de una tesis sobre evaluación y aseguramiento de agentes (diseño en el repo de investigación privado)

## 2026-10-26 SE-469 PROPOSED

Alta desde la síntesis de una tesis sobre evaluación y aseguramiento de agentes (diseño en el repo de investigación privado)

## 2026-10-26 SE-468 PROPOSED

Alta desde la síntesis de una tesis sobre evaluación y aseguramiento de agentes (diseño en el repo de investigación privado)

## 2026-10-27 SE-463 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-446 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-462 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-467 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-465 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-466 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-454 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-458 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-459 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-461 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-457 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-401 APPROVED

operadora, AskUserQuestion 2026-10-27 (alcance aprobado: solo F0, de solo lectura)

## 2026-10-27 SE-443 APPROVED

operadora, AskUserQuestion 2026-10-27 (alcance aprobado: S1-S2)

## 2026-10-27 SE-449 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-460 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-448 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-447 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-450 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-408 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-409 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-27 SE-452 APPROVED

operadora, AskUserQuestion 2026-10-27

## 2026-10-24 SE-467 PROPOSED

Alta desde la medición de la decisión D2 de SE-456 (sesgo de idioma del auditor de tests)

## 2026-10-23 SE-457 PROPOSED

Alta junto con la skill harness-architecture (PR #1361)

## 2026-10-23 SE-466 PROPOSED

Alta desde el triaje de code scanning (PR #1363)

## 2026-10-23 SE-465 PROPOSED

Alta desde el triaje de code scanning (PR #1363)

## 2026-10-23 SE-464 PROPOSED

Alta desde el triaje de code scanning (PR #1363)

## 2026-10-23 SE-463 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-462 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-461 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-460 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-459 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-458 PROPOSED

Alta desde investigación de arquitectura agéntica (2026-10-23); fuentes del informe (no todas verificadas; ver la PR)

## 2026-10-23 SE-456 APPROVED

operadora, AskUserQuestion 2026-10-23

## 2026-10-23 SE-455 APPROVED

operadora, AskUserQuestion 2026-10-23

## 2026-10-20 SE-451 APPROVED

operadora, AskUserQuestion 2026-10-20: DCO (no CLA)

## 2026-10-20 SE-453 APPROVED

operadora, AskUserQuestion 2026-10-20 (sprint nocturno de Savia)

## 2026-10-20 SE-445 APPROVED

operadora, AskUserQuestion 2026-10-20 (sprint nocturno de Savia)

## 2026-10-20 SE-444 APPROVED

operadora, AskUserQuestion 2026-10-20 (sprint nocturno de Savia)

## 2026-10-20 SE-442 APPROVED

operadora, AskUserQuestion 2026-10-20 (sprint nocturno de Savia)

## 2026-10-20 SE-454 PROPOSED

Invariantes negativos como tests sobre fuentes sensibles y aserción de red en analizadores de contenido no confiable

## 2026-10-20 SE-453 PROPOSED

Contrato de resultado de los gates: limpio, hallazgos y desconocido; guards blocking que no salen 0 sin evaluar

## 2026-10-20 SE-452 PROPOSED

Suite de conformidad ejecutable publicada junto a cada contrato de interoperabilidad; piloto sobre un contrato

## 2026-10-20 SE-451 PROPOSED

Gobernanza de contribuciones: DCO frente a CLA y metadatos de licencia por fichero; recomendación DCO, decisión pendiente

## 2026-10-20 SE-450 PROPOSED

Instaladores aditivos e idempotentes y propiedad de procesos con identidad de arranque

## 2026-10-20 SE-449 PROPOSED

Estado epistémico en hallazgos e informes: observado, derivado, inferido, desconocido

## 2026-10-20 SE-448 PROPOSED

Fuga por salida de contenido externo: token canario, lista de destinos de URL e ID estable de hallazgos

## 2026-10-20 SE-447 PROPOSED

Contexto acotado en sesiones largas: una sola captura viva, tope absoluto de compactación y clasificación de acciones de riesgo

## 2026-10-20 SE-446 PROPOSED

Canal de aprobación inalcanzable para el agente: prueba de autoaprobación y mitigación

## 2026-10-20 SE-445 PROPOSED

Salvaguardas de ejecución autónoma: repetición bloqueante, presupuesto de turnos, revisor de acciones y criterio de éxito

## 2026-10-20 SE-444 PROPOSED

Autoridad del verificador en los criterios de aceptación y cobertura no verificada explícita

## 2026-10-20 SE-443 PROPOSED

Gobierno de conectores MCP: malware de paquetes, secretos tipados, importación, política por herramienta y doctrina de diseño

## 2026-10-20 SE-442 PROPOSED

Cadena de suministro de la CI: acciones fijadas por SHA, Dependabot, CodeQL, Scorecard y divulgación coordinada

## 2026-10-20 SE-428 IMPLEMENTING

Delta OpenCode v2: motor v2 con v1 congelado, un serve por espacio, pin por operaciones usadas, attach por --server (D1-D4, D7)

## 2026-10-20 SE-434 APPROVED

Delta OpenCode v2: un serve por espacio, policies y permissions, external_directory ask (D2, D6)

## 2026-10-14 SE-439 APPROVED

AskUserQuestion 2026-10-14: aprobada con las recomendaciones de Savia en las cuatro decisiones (base, agentes, arranque y prioridad)

## 2026-10-14 SE-439 PROPOSED

Savia Space como sesión gráfica agéntica sobre Linux, sustituto del entorno de escritorio

## 2026-10-13 SE-406 DEFERRED

Aparcada: los avisos y el Relay de Soul van por la app móvil de Savia Space (SE-430, SE-431 D3); hoy la app consulta cada 15 minutos o más, y se revisa cuando se decida el push propio de SE-430 (D3).

## 2026-10-13 SE-436 APPROVED

Delta: con proveedor en la nube, lecturas de cúpulas N3+ denegadas sin pregunta y N2 con confirmación y recibo, también por vault_*

## 2026-10-13 SE-435 APPROVED

Delta: D1 primero; paquetes y releases públicas (D2–D4) al final, con el resto de Savia Space completo

## 2026-10-13 SE-431 APPROVED

Delta: con perfil en la nube, Soul no envía N3+ y solo envía N2 con confirmación y recibo; Relay por la app móvil de Space (D3)

## 2026-10-13 SE-429 APPROVED

Delta: A2A apagado por defecto (solo por configuración expresa) y sin notificaciones push A2A en 0.4

## 2026-10-07 SE-434 APPROVED

Delta FS-6b (D-MED-9): el motor corre con las máscaras N2 y el bash del agente va por intermediario sin anidar; aprobado con condición APTO de rev-fs6b REV5

## 2026-10-06 SE-436 APPROVED

operadora, AskUserQuestion 2026-10-06: aprobada con las recomendaciones de Savia (D30-1..6, D23-14)

## 2026-10-06 SE-436 PROPOSED

Propuesta tras la validación e2e del gallinero (huecos G-01, G-02, G-03, G-06, G-07)

## 2026-10-06 SE-431 APPROVED

operadora, AskUserQuestion 2026-10-06

## 2026-10-05 SE-435 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-05: «Apruebo, empieza por D1»)

## 2026-10-05 SE-435 PROPOSED

Propuesta tras D-MED-7 (AskUserQuestion 2026-10-05)

## 2026-10-05 SE-432 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-05)

## 2026-10-05 SE-430 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-05)

## 2026-10-05 SE-429 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-05)

## 2026-10-05 SE-434 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-05: «Apruebo, pero S1 y S2 a la vez»); decisiones D-MED-1..6

## 2026-10-04 SE-433 APPROVED

Aprobada por la operadora (AskUserQuestion 2026-10-04: «Apruebo SE-433»). D1 cambia después a autorización por respuesta en la sesión orquestadora.

## 2026-10-04 SE-433 PROPOSED

merge-sprint: merges en serie de una lista congelada de PRs firmada antes por la operadora; ejecutor determinista; las salidas de agentes solo restan.

## 2026-10-03 SE-428 IMPLEMENTING

La operadora sube el WIP a 4 con un hueco temporal solo para Savia Space (addendum ADR-002); Space es frontend de Savia sin ampliar autoridad.

## 2026-10-03 SE-432 PROPOSED

Savia Space: escritorio infinito y experiencia; superficie principal del sustituto (SE-428), apariencia gestionada por la persona.

## 2026-10-02 SE-431 PROPOSED

Savia Soul: bucle continuo configurable y bajo demanda dentro de Space; A2A con otros bots y mensajería con la operadora.

## 2026-10-02 SE-430 PROPOSED

Savia Space Mobile: app Android nueva, cliente de Space por red local o VPN, aprobación con biometría.

## 2026-10-02 SE-429 PROPOSED

Savia Space interoperable: API JWT/OpenAPI, MCP y A2A; recibos firmados; compatible con AEK, AEOS y TEE.

## 2026-10-02 SE-428 PROPOSED

Savia Space como sustituto de OpenCode, con OpenCode como motor (mandato original y decisiones de la operadora).

## 2026-10-02 SE-426 IMPLEMENTING

Aprobada por la operadora y en el hueco libre del WIP (3/3). Paso 1: código y tests sin tocar la CI.

## 2026-10-02 SE-426 APPROVED

Aprobada por la operadora; el secreto de CI lo crea Savia tras el paso 1.

## 2026-10-02 SE-426 PROPOSED

Firma de confidencialidad con secreto de CI y HMAC siempre verificado (decisión de la operadora
del 27/09). RCA del handback hmac-signature-ci-20260927: falso positivo del gate de soberanía,
corregido por #1162. Pendiente de aprobación.

## 2026-10-01 SE-405 IMPLEMENTED

Coste por subagente, snapshots de config y timeline de memoria (#1169). AC1–AC9 verificados el
2026-10-01 (29 BATS). Graduada por la operadora; no ocupaba WIP.

## 2026-10-01 SE-402 IMPLEMENTED

Registro de ediciones atribuidas (#1168). AC1–AC7 verificados el 2026-10-01 (15 BATS, hook p95
20 ms). Graduada por la operadora; no ocupaba WIP.

## 2026-10-01 SE-424 IMPLEMENTED

Arreglos de la revisión S02 de Vaults/Files: H1 #1204, H2 #1205, H3 #1206, H4 #1213. Graduada
por la operadora; no ocupaba WIP.

## 2026-10-01 SE-425 IMPLEMENTED

Lockfiles de npm versionados (scripts/, savia-vaults), `npm ci` en CI, auditoría sobre los locks y
job de CI de la suite de savia-vaults (#1220). Graduada por la operadora; sale del WIP.

## 2026-10-01 SE-425 IMPLEMENTING

Lockfiles y CI de savia-vaults entran en el WIP en el hueco de SE-423, por decisión de la operadora.

## 2026-10-01 SE-423 IMPLEMENTED

Identidad mínima completa: PR 1 #1216 (credenciales con caducidad, migración) y PR 2 #1218 (A2A
por usuario, cortes de stream, svt1 ligado, listas por subjectId, `user rename`). Desviaciones en
la spec (CLI sin tokens, receipts sin identidad). Graduada por la operadora; sale del WIP.

## 2026-10-01 SE-425 APPROVED

Lockfiles de npm versionados (scripts/, savia-vaults), `npm ci` en CI y job de CI para la suite
de savia-vaults (D1). savia-web y savia-monitor cuando se toquen (D2). Espera hueco WIP.

## 2026-10-01 SE-425 PROPOSED

Lockfiles de npm versionados (scripts/, savia-vaults) y CI de savia-vaults: hueco real del
auditor externo de SE-407 S4. Pendiente de decisión de la operadora (D1/D2).

## 2026-10-01 SE-423 IMPLEMENTING

Identidad mínima entra en el WIP en el hueco de SE-407, por decisión de la operadora.
Dos PR: credenciales con caducidad y migración; PDP común, streams y A2A.

## 2026-10-01 SE-407 IMPLEMENTED

Predicado de estado consistente completo: S1 #1208, S2 #1209, S3 #1210, S4 #1214 (auditor
externo fijado). Graduada por decisión de la operadora; sale del WIP.

## 2026-10-01 SE-416 IMPLEMENTED

Instalador sin consola graduado tras SE-424 H4 (#1213): los modelos del lector de PDF se
instalan con manifiesto SHA-256; PDF READY con HOME limpio. Decisión de la operadora.

## 2026-10-01 SE-412 IMPLEMENTED

Graduada con AC3 no cumplido (CLI ~500 ms frente a < 400 ms, límite de MiniSearch) y aceptado
por la operadora; para agentes, MCP (7–32 ms) o vault_rag.

## 2026-10-01 SE-422 IMPLEMENTED

Graduada por decisión de la operadora tras integrar SE-424 H1 (#1204), que cerraba su único
bloqueo (ficheros de más de 2 GiB sin analizar). PR #1202; evidencia S02 y resultados H1.

## 2026-10-01 SE-421 IMPLEMENTED

Graduada por decisión de la operadora tras integrar SE-424 H1 (#1204), que cerraba su único
bloqueo (ficheros de más de 2 GiB sin analizar). PR #1201; evidencia S02 y resultados H1.

## 2026-09-30 SE-424 APPROVED

Arreglos de la revisión S02: escaneo que no cubre > 2 GiB falla cerrado (H1), guarda de A2A
(H2), revocación en caliente en MCP (H3) y modelos del lector de PDF en files setup (H4).
Aprobados por la operadora, un PR Draft por arreglo. Bloquea graduar SE-416, SE-421 y SE-422.

## 2026-09-30 SE-423 APPROVED

Identidad mínima de SaviaVaults: Subject, credenciales con caducidad y revocación individual,
PDP común en MCP/A2A/HTTP/CLI y corte de streams. Aprobada por la operadora: tokens migrados
caducan a los 365 días; SAVIA_VAULTS_TOKEN obsoleto con aviso una versión.

## 2026-09-30 SE-420 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1200; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-419 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1199; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-418 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1198; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-417 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1197; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-415 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1195; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-414 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1194; suite 721/721 sobre c9b42de5. AC9 parcial declarado.

## 2026-09-30 SE-413 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1193; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-411 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1190; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-410 IMPLEMENTED

Graduada tras la revisión S02 (docs/evidence/S02-vaults-files-review-20260930.md) por decisión de la operadora («9 limpias ahora»).
PR #1188; suite 721/721 sobre c9b42de5.

## 2026-09-30 SE-422 APPROVED

Savia Files: API HTTP (serve --transport http) con subida reanudable tus 1.0 propia,
descarga por rangos, usuarios por persona y autorizaciones acotadas para delegar subidas
y descargas desde el chat. Aprobada por la operadora junto a SE-421.

## 2026-09-30 SE-421 APPROVED

Savia Files: almacén en streaming (hasta 10 GiB, rangos, cifrado frame a frame, antivirus
por stdin, tope de extracción). Primera mitad de D09 tratada como producto open source;
la API HTTP con tus 1.0 es SE-422. Aprobadas ambas por la operadora, PR por spec.

## 2026-09-30 SE-420 APPROVED

SaviaVaults: una nota con confidentiality mayor que su cúpula deja de servirse por
MCP y A2A (antes solo RAG la omitía), y vault_write la rechaza. Aprobada por la operadora:
oculta para todos, admin incluido, como hace RAG.

## 2026-09-30 ROADMAP REPRIORITIZED

Recopilación y orden de próximas sesiones solicitados por la operadora. Se
conservan ADR-002, fases A–F y WIP SE-407/376/396 (3 + 1 Labs). Cola canónica
S01–S09 en `planning-state.json → route.session_plan`: estado consistente,
seguridad y revisión de entregas, deuda certificada, graduación operacional,
frontera TEE/AEK, conformidad, kernel mínimo, adopción y pilotos.
Necesidad/urgencia/valor/desbloqueos/esfuerzo son cualitativos; sin ROI inventado.
Integraciones SE-402–405 y SE-410–419 verificadas en main se registran como
`delivery`, sin inventar `completion` ni transiciones a IMPLEMENTED. H04 ya
implementado en #1183, sin ejecución real. Los pendientes privados de Labs
permanecen en la cúpula. Inventario: `docs/roadmap-inventory-20260930.md`.

## 2026-09-30 SE-419 APPROVED

Savia Files: permisos por documento (listas readers/writers que restringen y nivel del
documento con la tabla de roles), aplicados también a cada hit de vault_rag con la
política actual. Aprobada por la operadora; la política la cambia un writer con acceso.

## 2026-09-30 SE-418 APPROVED

Savia Files: ledger git privado por cúpula (sin remoto) como autoridad, journal
node:sqlite con outbox e idempotencia, y receipts Ed25519 con clave propia.
Aprobada por la operadora, con D02 (ACL por documento) en una spec aparte.

## 2026-09-30 SE-417 APPROVED

Savia Files: cifrado en reposo (N3/N4 siempre, N1/N2 opcional), borrado
criptográfico, rotación y migración sin re-embeber, e índice RAG cifrado. Copia de
seguridad con las claves por otro canal y recuperación con frase. Aprobada por la
operadora con la clave en fichero aparte y la subida de claves configurable.

## 2026-09-30 SE-416 APPROVED

Instalador de las dependencias de Savia Files sin consola ni administrador, para que
Savia pueda instalarlas por un PM o analista: lector de documentos y ClamAV oficial
desempaquetado. Aprobada por la operadora con antivirus por lote y solo Linux.

## 2026-09-30 SE-415 APPROVED

Savia Files: fidelidad de extracción y cobertura honesta (PDF escaneados, JSON
grandes, notas PPTX, contexto de celdas XLSX, Windows-1252, worker por lotes).
Aprobada por la operadora junto a SE-414.

## 2026-09-30 SE-414 APPROVED

Savia Files: robustez y seguridad del MVP, a partir de la evaluación local
(bomba de descompresión, workers sin límite, nombres invisibles, home por symlink,
extracción no ligada, lock sin espera, manifiesto único). Aprobada por la operadora
junto a SE-415 («PR por spec»); se estabiliza el MVP antes de crecer.

## 2026-09-30 SE-413 APPROVED

Savia Files (MVP): originales inmutables por cúpula, extracción con localizador
(página, diapositiva, elemento, celda, fila, clave), fuente de Savia RAG con cita
y borrado real. Aprobada por la operadora como MVP recortado; el resto de la línea
se abrirá como delta-specs por slice.

## 2026-09-29 SE-412 APPROVED

Higiene y arranque en frío de `vault_search` (solo markdown, tags reales, caché
persistente, JSON compacto) y corrección del fallo intermitente del fan-out.
Aprobada por la operadora en chat.

## 2026-09-29 SE-411 APPROVED

Aprobada por la operadora para implementar.

## 2026-09-29 SE-411 PROPOSED

Eficiencia de Savia RAG: cinco defectos medidos (fusión entre cúpulas dependiente
del orden, caché de índices menor que las cúpulas habilitadas, descarga del modelo,
respuesta inflada y arranque en frío de la CLI). Pendiente de aprobación.

## 2026-09-29 SE-410 APPROVED

Savia RAG: búsqueda híbrida paralela en SaviaVaults (MCP + CLI) y política dinámica
de embeddings. Aprobada por la operadora; se implementa en una PR sin ocupar WIP.

## 2026-09-29 SE-407 APPROVED IMPLEMENTING

Entra en el WIP sustituyendo a SE-378 (decisión de la operadora, repriorización por valor).

## 2026-09-29 SE-378 IMPLEMENTING DEFERRED

Sale del WIP a favor de SE-407. Lo mergeado permanece; retoma en la Fase A.

## 2026-09-29 SE-409 PROPOSED

Bucle experiencia → skill con curación y retirada (referencia: hermes-agent;
análisis no verificado, S0 lee la fuente). Fase D, P3.

## 2026-09-29 SE-408 PROPOSED

Automatización móvil por árbol de accesibilidad (mobile-mcp) con telemetría
desactivada verificada, versión fijada y herramientas de nube denegadas. Fase E, P2.

## 2026-09-29 SE-407 APPROVED

Predicado único de estado consistente (frescura de artefactos generados en
validate-ci-local.sh) y cierre de sesión limpio. Fase A, P0. Aprobada por la
operadora; sustituirá a SE-378 en el WIP.

## 2026-09-27 SE-406 PROPOSED

Savia Relay: canal activo con la operadora por WhatsApp. Propuesta para revisión
(decisiones D1-D8 abiertas); nada se implementa hasta su aprobación.

## 2026-09-27 SE-405 APPROVED

Coste por subagente en el ledger de runs, snapshots de configuración y timeline
de memoria (P5-P7 de output/research/harness-mejoras-20260927.md).

## 2026-09-27 SE-404 APPROVED

G13 v2 (specs en docs/specs, formatos de AC, globs, Fix-trace) y una corrección
por revisión en el Court (P3-P4). Riesgo L3: revisión explícita del PR.

## 2026-09-27 SE-403 APPROVED

Trazas crudas, frontera y hash de selección para el runner de SE-384 (P1).

## 2026-09-27 SE-402 APPROVED

Registro de ediciones atribuidas y gate advisory G19 (P2). Aprobación de la
operadora: "Redacta todas las specs que necesites y adelante con todas las
propuestas en sprint nocturno".

## 2026-09-27 SE-376 IMPLEMENTING

Reapertura de deuda (decisión de la operadora). El wave 1 de #1097 declaró
"deuda 133→48, objetivo cumplido" creando 121 tests de presencia (score 23 en el
auditor, fallidos desde su creación por un patrón anclado) y marcando 130 skills
`stable` sin evidencia; el wave 2 (#1100) añadió 5 más del mismo tipo que
afirmaban un estado no alcanzado. Calibrated exige ahora test certificado (>=80).
Deuda real 128/137 (125/134 antes de las 3 skills GRC de #1142); presupuesto vuelve a wave 0 (baseline 133). Se retiran los
126 tests de presencia.

## 2026-09-26 SE-375 IMPLEMENTED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PR #1083 (S1); S2 rule/hook kinds y vistas derivadas pendientes

## 2026-09-26 SE-376 IMPLEMENTING

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PRs #1097 y #1100: waves 1-2 redujeron deuda 133→48; objetivo final 0 o excepciones aprobadas permanece pendiente. Fase ADR-002: A.

## 2026-09-26 SE-377 DEFERRED

ADR-002: aplazada a fase C; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-378 IMPLEMENTING

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PR #1085: planning-state canónico, CLI roadmap y vista generada mergeados; reconciliación factual continua pendiente. Fase ADR-002: A.

## 2026-09-26 SE-379 IMPLEMENTED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PR #1082

## 2026-09-26 SE-380 DEFERRED

ADR-002: aplazada a fase D; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-381 DEFERRED

ADR-002: aplazada a fase C; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-383 DEFERRED

ADR-002: aplazada a fase C; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-384 DEFERRED

ADR-002: aplazada a fase C; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-385 DEFERRED

ADR-002: aplazada a aparcado (tras Gate D); lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-386 DEFERRED

ADR-002: aplazada a fase B; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-387 DEFERRED

ADR-002: aplazada a fase C; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-388 DEFERRED

ADR-002: aplazada a fase D; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-389 DEFERRED

ADR-002: aplazada a aparcado (tras Gate D); lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-390 DEFERRED

ADR-002: aplazada a fase E; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-391 DEFERRED

ADR-002: aplazada a fase D; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-392 APPROVED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: Spec persistida; equivalencia funcional y E2E aún no demostradas. Fase ADR-002: D.

## 2026-09-26 SE-393 DEFERRED

ADR-002: aplazada a fase B; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-394 DEFERRED

ADR-002: aplazada a fase B; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-395 APPROVED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PR #1122: aislamiento de grafo por dome. PR #1131: V02 de cache por principal/policy/contenido, provenance y límites mergeada con 349 tests SaviaVaults. Experimento adaptativo permanece pendiente. Fase ADR-002: E.

## 2026-09-26 SE-396 IMPLEMENTING

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: PRs #1112/#1113/#1122/#1129/#1130/#1131/#1132/#1133/#1135 mergeadas. H02/H10/A01b/A01c: autoridad previa al executor, composición aislada y sustitución operacional Codex/OpenCode. Auditoría AC local: docs/evidence/SE-396-closure-review-20260924.md; 127 tests dual-cli, 18 de planificación y gate canónico previo 6/6. Doctor nativo permanece DEGRADED_SAFE; recibo A01c requiere revisión de procedencia. Fase ADR-002: B.

## 2026-09-26 SE-397 DEFERRED

ADR-002: aplazada a fase D; lo mergeado permanece. Transición aplicada en PR #1140 sin registro en LOG.md; se registra ahora (SE-378).

## 2026-09-26 SE-398 APPROVED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: docs/specs/SE-398-f0-desktop-runtime-discovery.md. Fase ADR-002: E.

## 2026-09-26 SE-399 APPROVED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: docs/specs/SE-399-f0-installer-discovery.md. Fase ADR-002: E.

## 2026-09-26 SE-400 APPROVED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: docs/specs/SE-400-f0-model-agnostic-ablation-inventory.md. Fase ADR-002: D.

## 2026-09-26 SE-401 PROPOSED

Backfill SE-378: estado vigente en planning-state; la transición original no se registró en LOG.md. Evidencia: docs/specs/SE-401-intent-to-effect-execution-architecture.spec.md. Fase ADR-002: B.

## 2026-09-19 SE-397 F5A IMPLEMENTED_PENDING_HUMAN_REVIEW

Fast exit implementado con oracle 13/13, p50 local `49 -> 6` ms y p95
`50 -> 7` ms. Entradas ambiguas, relevantes y coincidencias históricas
embebidas conservan la ruta completa. 26 BATS, 38 unit y 9 SAM BATS verdes;
sin cambios de reglas, settings, authority ni SLO. Merge pendiente de revisión.

## 2026-09-19 SE-397 F5A APPROVED

Aprobada explícitamente la revisión `0024781c`. Autoriza caracterización,
benchmark local y fast exit solo bajo paridad completa y umbrales GO/NO_GO; no
autoriza merge, publicación, cambios de authority ni el resto de F5.

## 2026-09-19 SE-397 F5A PROPOSED

Propuesto fast exit por relevancia para `validate-bash-global.sh`, condicionado
a paridad completa del corpus y mejora p50 mínima del 30%. La evidencia local
sitúa gobernanza en 52 de 54 ms de SAFE_BASH. Sin cambio de reglas, settings,
authority ni SLO; el resto de F5 y F6–F10 permanece pendiente.

## 2026-09-19 SE-397 F4 MERGED

Operational Trace integrado en `main` mediante PR #1127. SAM/SCM frescos,
observaciones report-only y sin elevación de authority.

## 2026-09-19 SE-397 F4 IMPLEMENTED_PENDING_HUMAN_REVIEW

Implementado Operational Trace local y report-only: eventos cerrados,
proyección determinista, gaps explícitos, correlación opcional de receipts y
baseline READ/SAFE_BASH controlado. 17 unit + 26 BATS verdes; SAM/SCM frescos.
Sin SLO, export, enforcement, instrumentación nativa ni elevación de authority.
F5–F10 permanecen pendientes.

## 2026-09-16 SE-397 F4 PROPOSED

Propuesto Operational Trace local y report-only: observaciones separadas del
SAM, paths formados solo por nodos existentes, gaps explícitos y baseline
end-to-end controlado para reconciliar SE-037. Sin instrumentación nativa de
frontends, SLO, optimización, export, enforcement ni elevación de authority.

## 2026-09-16 SE-397 F3 IMPLEMENTED_PENDING_HUMAN_REVIEW

Implementada la verificación arquitectónica report-only: drift declarado vs
descubierto con bindings explícitos, claim/evidence con gaps visibles e impacto
de grafo acotado. Se corrigió además la provenance inestable tras squash/rebase.
21 unit + 7 BATS verdes; sin inferencia semántica, enforcement ni elevación de
authority. F4–F10 permanecen pendientes.

## 2026-09-14 SE-397 F2 IMPLEMENTED_PENDING_HUMAN_REVIEW

Implementado el Runtime & Authority Model declarado y report-only: seis flujos,
efectos, riesgos, autoridad de ejecución delegada, gates humanos y estados de
fallo bajo schema SAM v2. 17 unit + 6 BATS verdes; sin enforcement, decisiones,
receipts ni observación runtime. F3–F10 permanecen pendientes.

## 2026-09-13 SE-397 F1 IMPLEMENTED_PENDING_HUMAN_REVIEW

Implementado el SAM mínimo read-only: contrato y schema cerrados, declaraciones
por referencia, proyección determinista sobre el capability registry y vistas
foundation/capabilities/structural report-only. 11 unit + 5 BATS verdes. No
modela runtime ni gradúa evidencia/authority; F2–F10 permanecen pendientes.

## 2026-09-10 SE-400 PROPOSED→APPROVED; F0 READY_FOR_HUMAN_REVIEW

La operadora ordena añadir SE-400 al roadmap e implementarla. Su instrucción
inmediata limita el trabajo a un inventario model-agnostic F0: sin delete,
move, deprecation, pack migration ni F1. Las clasificaciones son provisionales
y no autorizan retirada física.

## 2026-09-10 SE-398/SE-399 PROPOSED→APPROVED; F0 READY_FOR_HUMAN_REVIEW

La operadora ordena persistir e implementar ambas specs. Su instrucción
inmediata limita la ejecución a F0: se completaron la reconciliación de
runtimes/surfaces Desktop y el inventario del instalador. SAM continúa sin F1,
ninguna Desktop se declara SUPPORTED y no se implementó engine, GUI ni adapter.

## 2026-09-09 SE-397 F0 APPROVED_WITH_CONCERNS
La operadora aprueba F0 y el trabajo pendiente. F1–F10 quedan autorizadas con
sus gates de fase; `.scm/` será la proyección inicial, SQLite seguirá siendo
cache y drift/impact permanecen report-only. Sin elevación de authority.

## 2026-09-08 SE-397 PROPOSED→APPROVED
Savia Architectural Self-Knowledge & Operational Excellence. Aprobación humana
explícita; ejecución inmediata limitada a F0 (reconciliación report-only).
F1–F10 conservan gate humano tras revisar el informe F0.

## 2026-09-01 SE-365 APPROVED→IMPLEMENTED
Company as Code (renumerado de SE-265, que colisionaba con court-model-tiers):
estándar de entidades organizacionales como código. org-registrar.py valida
(frontmatter común, vocabulario de relaciones cerrado, consistencia referencial,
origin/source SE-352), indexa el grafo company/projects/resources, propone con
escritura mediada. Skill org-registrar + grafo piloto (5 entidades). 6 pytest + 5 bats.

## 2026-08-31 SE-359 APPROVED→IMPLEMENTED
REVIEW.md policy (origen Anthropic playbook Stage 5): passes canónicos, vocab
cerrado Important|Nit, cap 5 nits, exclusiones; review-policy-parse.py. 7 pytest + 7 bats.

## 2026-08-31 SE-364 APPROVED→IMPLEMENTED
Bucle de evidencia (origen Anthropic playbook): evidence-capture.py captura
intervenciones/rechazos de ledgers locales → corpus de evals discriminantes
(filtro N3/N3b/N4b), evidence-capture.sh integra con runner SPEC-151.
5 pytest + 4 bats verdes.

## 2026-08-31 SE-363 APPROVED→IMPLEMENTED
Registros-no-archivos (origen Anthropic playbook): governance-sync.py extrae CRIT
de CRITERIO.md a registro JSONL consultable (estado/aprobación), governance-query.sh.
Markdown = vista, registro = dato. 5 pytest + 5 bats verdes.

## 2026-08-31 SE-362 APPROVED→IMPLEMENTED
Risk Tiering (origen Anthropic playbook gobernanza ejecutable + modelo Amplitude):
risk-tier.py clasifica cambios T1-T4, push-pr --merge consulta el tier (T3/T4
bloqueado sin review humana aun con grant), doc risk-tiering.md. 7 pytest + 5 bats.

## 2026-08-31 SE-361 APPROVED→IMPLEMENTED
Presupuesto de tiempo de CI (origen Anthropic playbook): ci-duration-agg.py mide
duración por job (p50/p95), detecta over-budget 5min; ci-duration.sh.
Alimenta etapa ci de SE-360. 5 pytest + 4 bats verdes.

## 2026-08-31 SE-360 APPROVED→IMPLEMENTED
Costo por cambio aceptado (origen Anthropic playbook): acceptance-cost-agg.py
descompone time-to-acceptance por etapa desde ledgers locales (SE-349/355),
p50/p95 + bottleneck; acceptance-cost.sh. 6 pytest + 3 bats verdes.

## 2026-08-31 SE-358 APPROVED→IMPLEMENTED
plan.md verificado (origen Anthropic playbook Stage 3/5): plan-validate.py +
plan-diff-check.sh (sync plan↔diff, warn/block). 11 bats verdes.

## 2026-08-31 SE-357 APPROVED→IMPLEMENTED
Control Bands autónomas (origen Anthropic AI-Native SDLC Playbook Stage 6):
detección determinista sin LLM + tiers σ (1σ log, 2σ diagnose, 3σ propose),
control-bands.yaml, historial local, intent/ como re-entrada al pipeline.
12 bats verdes.

## 2026-08-31 SE-356 APPROVED→IMPLEMENTED
Skills Two-Layers (origen OpenClaw VISION): layer core/peripheral en 132 SKILL.md
(peripheral por defecto), skills-registry/INDEX.json + REVIEW.md (criterios de
promoción), skill-layer-check.sh. 8 bats verdes.

## 2026-08-31 SE-355 APPROVED→IMPLEMENTED
Audit Ledger metadata-only + decision receipts (origen OpenClaw 2.0):
audit-receipts.sh con vocabulario cerrado, enforced solo si gate gobernó,
ledger local data/audit sin prompts/PII, retention 30d batch, non-claims doc.
12 bats verdes.

## 2026-08-31 SE-352 APPROVED→IMPLEMENTED
Trust-Gated Memory (origen OpenClaw 2.0): origin class owner/agent/untrusted/system
en memory-store, taint de turno vía hook memory-origin-gate.sh, consolidación que
excluye untrusted/system, filtro search --min-origin, audit-origins. 15 bats verdes.

## 2026-08-31 SE-220 IMPLEMENTED
Speculative Tool Execution — S0 feasibility (PROCEED, acceptance_rate=1.00) + Slices 1-4.
Implementado en PR #874 (2026-06-26): predictor heurístico (`speculative-tool-predictor.py`),
orquestador (`speculative-tool-execution.py`), cache con flock+TTL 30s (`speculative-cache-manager.py`),
telemetría JSONL + dashboard (`speculative-telemetry-report.sh`), hooks pre-execute (S2) y
skill-preload (S3) registrados. 39 pytest + 35 bats verdes.

## 2026-06-24 SPEC-182 IMPLEMENTED
Bi-temporal timeline frontmatter on specs and decisions
SPEC-182 implementado: spec-timeline-append.py + spec-timeline-query.py + lifecycle --no-timeline + 10 back-fills + 21 tests

## 2026-06-23 SE-222 PROPOSED (S0 IMPLEMENTED)
OKF Adoptable Patterns — resource: URI + log.md + index.md.
S0 (resource: URI validator + 5 specs back-filled) implementado en PR #850.

## 2026-06-23 SE-220 PROPOSED
Speculative Tool Execution — draft+verify pattern (S0 feasibility BLOQUEANTE).

## 2026-06-23 LOG.md created (SE-222 S1)
Bootstrap entry — fichero creado a partir de este punto.
Nuevas transiciones se añaden al top.
