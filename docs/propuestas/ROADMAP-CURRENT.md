# Roadmap Current (GENERATED — no editar; fuente: planning-state.json)

Fase A · WIP 6/6. Estado y cola canónicos; ADR-002.

## Cola de sesiones (orden por gates, sin fechas)

- **S35 · P0 · fase A** — Fusiones sin cuello de botella
  Acción: Terminar la delegación de fusiones (#1787, SE-362 tier 4 y SE-512) y la aprobación por fusión (SE-488), y medir la cola (SE-556).
  Entrada: SE-488 en curso y SE-512 APPROVED; #1787 en borrador a la espera de la revisión de la operadora; SE-556 PROPOSED (medición con datos de GitHub y del registro local de fusiones). Lo que toca autoridad: revisión humana del PR concreto (SE-362).
  Salida: La operadora deja de intervenir en las fusiones rutinarias, y la espera, las repeticiones de CI y las puestas al día con main se miden antes y después del 2026-12-01.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: es el cuello de botella declarado de la operadora: la cola de fusión va antes que todo lo demás; esfuerzo: medición pequeña (SE-556, sin código de producto); delegación y SE-488 ya en curso.

- **S22 · P0 · fase A** — Gemelo operativo y Savia usable
  Acción: Terminar Soul Continuidad v1 y la app de conversación sobre lo ya fusionado (SE-490: PRs #1440–#1447); cada entrega se prueba en el dispositivo de la persona antes de pedirle nada. La puerta de comprensión (SE-505) ya rige como regla y como comprobación de validate.
  Entrada: Specs aprobadas; escenas y prototipo confirmados donde SE-505 lo exige. El código de Space vive en su repo; aquí se registra spec, evidencia y cierre.
  Salida: Una persona no técnica usa el gemelo y la app sin órdenes crípticas; AC de usabilidad verificados en su dispositivo; evidencia enlazada por AC.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: es el producto que se usa a diario; SE-514 y SE-507 se muestran aquí; esfuerzo: slices pequeños por pantalla o fuente; ocupa hueco WIP.

- **S26 · P0 · fase A** — Coste por turno: contexto fijo a la mitad y guardas sin bloqueos falsos
  Acción: Restos comprobados el 2026-12-25 sobre 8cf541cf0. SE-510: (AC-4) los hooks bash no registran sus bloqueos (ninguno en .claude/hooks ni .opencode/hooks usa guard_blocks; solo el plugin de OpenCode); (F3) pr-summary-gate.sh lee .pr-summary.md de CLAUDE_PROJECT_DIR y no del worktree donde corre gh (tests/test-se510-guard-allow-corpus.bats fija FALSE_BLOCK 1/4 F3); (AC-9) falta la semana de sombra en uso real (se-253-dispatcher-design.md, «Pendiente antes de registrar»); (AC-8) el despachador no está registrado (0 menciones en .claude/settings.json). SE-511: (AC-3) 6.273 tokens del proveedor frente a 5.000 (docs/evidence/SE-511-AC3-medicion.md; el texto pesa hoy lo mismo); la CI da PASS porque ci-extended-checks.sh juzga caracteres/4 (3.334 + 142 = 3.476); (AC-7) en OpenCode la tercera llamada idéntica no tiene guard TS (before-guards.ts). SE-557: sin código pendiente; el experimento salió «inconcluyente: no cambiar» (spec, resultado del 2026-12-23) y solo falta decidir la graduación.
  Entrada: Decisiones de la operadora: en SE-510, el envoltorio de docs/propuestas/propuesta-rediseno-resolvedor-SE-510.md para F3 y el registro de la sombra; en SE-511, qué deja de cargarse en cada turno.
  Salida: Tokens fijos por turno medidos antes y después en los dos frontends; bloqueos falsos contados antes y después; ningún guard de política debilitado.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: la cuota semanal se agotó dos noches seguidas (2026-11-07 y 2026-11-08) y paró la cola; abarata todo lo demás; esfuerzo: SE-510 medio; SE-511 medio; SE-557 solo decisión.

- **S23 · P0 · fase A** — Fundamentos de efectos y autoridad: construir en orden
  Acción: Construir en este orden: SE-488 (aprobación por fusión), SE-508 (control previo de MCP y WebFetch: hoy no hay ninguno, arranca en observación), SE-498 (STOP y revocación), SE-496 (contrato de delegación). SE-512 se aprueba por el camino de SE-488, sin tercer formato de firma. SE-491, SE-499 y SE-494 siguen por decidir; SE-502 queda aplazada hasta tener las tres primeras. Slice SE-559: latencia de detección de Pulse medida y mapeo de fallos de parada contra los tests de SE-498 y SE-518, con un máximo de 3 tests nuevos; sin escucha de red.
  Entrada: SE-496, SE-498 y SE-508 aprobadas (2026-11-09, escenas confirmadas); falta el prototipo S0 de cada una antes de S1. Una en curso cada vez; riesgo alto: revisión humana del PR concreto. SE-512, SE-491, SE-499 y SE-494 siguen PROPOSED.
  Aparcado: SE-498 F3 y R7 — bloqueada por spec retirada (SE-493); decisión de la operadora 2026-11-19: rediseñar a partir del 26-11 sobre el registro existente
  Salida: Cada spec decidida; las aprobadas con sus AC y pruebas negativas en los dos frontends; ninguna ruta de efecto nueva sin su gate.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: Savia Viva (SE-515 S3–S4), el sprint nocturno y el modo mediado de Space dependen de este bloque; esfuerzo: cinco specs medianas en serie; cuatro decisiones pendientes.

- **S27 · P0 · fase A** — Revisión de graduación de lo ya entregado
  Acción: Restos comprobados el 2026-12-25 sobre 8cf541cf0. SE-433, en scripts/merge-sprint.sh: (AC-15) main_ci da pass con skipped, neutral, action_required, startup_failure y stale (filtro jq ejecutado); (AC-21) park() no cuenta aparcamientos seguidos; (AC-05) cmd_grant copia TTL y máximo de la política sin topes; (AC-14) no crea tarea de causa raíz (0 menciones de tasks/); (AC-02 y 03) la regla y la spec exigen render-question, que no existe; (AC-27) MERGED no lleva head_signed, review_sha256, ci_run_ids, required_checks, main_ci_run_ids ni started_at. SE-387 (DEFERRED): F2, F3 y F4 sin quien los llame (coherence-gates.sh marca DECLARED); deuda 116 frente a objetivo ≤ 95 (debt-budget-check.sh); prueba comparativa con 17 de 32 tareas sin ejecutar y 2 fallos (tests/self-evolution/results/aggregate.json). SE-453: sin probar las reglas Semgrep (la capa no analiza nada sin Semgrep instalado); la enmienda del 2026-12-01 con la tabla E1/E2 sigue propuesta; D3 sin cerrar. SE-484: (AC-8) falta la prueba interactiva en Claude Code y OpenCode; la evidencia es simulada (docs/evidence/graduacion-s27/SE-484.md). SE-442: 36 alertas de code scanning abiertas, 2 críticas y 15 altas (API de GitHub); pr-agent sin hash en .github/workflows/templates/pr-agent-review.yml, excepción registrada con un pin por defecto que no existe. SE-378: decidir depends_on o retirar «prioridades contradictorias» (spec §6). SE-455: (D1) las citas legales siguen marcadas «pendiente de verificación» en la skill de ingeniería inversa. SE-456: la respuesta a D1 no consta en la spec. SE-558 (PROPOSED): sin implementar; layer repetida en las tres skills GRC y nuclei-scanning sigue deduplicando por CWE. Ya en main y fuera de la cola: SE-468 AC5 (#1675); SE-395, con AC15 y AC16 escritos (logReceipt en audit-logger.ts y federation/adaptive/explain.ts; explainSelection solo la llaman sus tests); SE-403, con RESTO-403-a (#1675) y b (#1803). Las notas de registro de SE-395 y SE-403 son anteriores y aún los dan por pendientes. Pendientes solo de graduar: SE-468.
  Entrada: Evidencia de graduación en docs/evidence/graduacion-s27/. Decisiones de la operadora en SE-433 (construir render-question o enmendar), SE-442 (descartes), SE-453 (E1/E2, D3, Semgrep), SE-378, SE-455 y SE-558. Cada resto de código se hace como slice con test que falle antes y pase después.
  Salida: Cada NO graduada con su falta cerrada o enmendada, y cada resto hecho o retirado por decisión de la operadora.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: deja la cola con solo los restos reales de lo ya entregado; sin código nuevo de producto salvo los slices pequeños citados; esfuerzo: slices pequeños salvo SE-433 AC-02/03 y SE-387 (M); sin hueco WIP.

- **S03 · P0 · fase A** — Deuda de calidad con pruebas de comportamiento
  Acción: Remedir deuda certificada y elegir el siguiente grupo por riesgo/uso; conservar umbral >=80 y ratchet; usar #1180 como evidencia de entrega, no como cierre de toda la wave. SE-467 aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): no se ejecuta hasta reactivarla.
  Entrada: WIP actual; inventario actualizado; aprobación de avance de wave cuando corresponda.
  Salida: Reducción de deuda demostrada por comportamiento discriminante, baseline publicado y excepciones explícitas; no certificar por presencia de ficheros.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: hace fiables los gates; esfuerzo: grupo pequeño; no prometer cierre de 128 skills por sesión.

- **S04 · P0 · fase B** — Graduación operacional del harness
  Acción: Ejecutar H04 con autorización específica; revisión humana H09 y procedencia A01c; actualizar completion por AC y decidir cierre.
  Entrada: Baseline A demostrado; H04 real requiere autorización y coste; sin autograduación.
  Salida: H04/H09 y regresión operacional documentadas; completion y revisión humana; límites L3/L4 intactos.
  Necesidad: alta; urgencia: alta; valor: alto; desbloqueo: abre frontera TEE/AEK; esfuerzo: 4-8 h de análisis compartido históricamente estimadas; costes de canaries a acordar.

- **S24 · P1 · fase A** — Savia Viva A0: auditoría del estado real y sondas, sin cambios de autoridad
  Acción: Slice S0 de las dos specs vigentes de Savia Viva R6 (SE-514 y SE-515): matriz de cobertura de rutas de efecto por frontend, desglose del recall por criterio, tabla de soporte de cambio en caliente por harness, medición de peticiones a la persona y fixtures de las sondas P0–P15. Solo lectura y fixtures.
  Entrada: SE-514 y SE-515 aprobadas (2026-11-09) con escenas confirmadas; S0 es solo lectura y fixtures, más el prototipo de SE-514. No ocupa hueco WIP.
  Salida: Informe con observado, inferido y no verificado, commits y hashes fijados, dominio piloto elegido con tres casos y tres contraejemplos, y condiciones de NO-GO escritas antes de medir.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: decide si el resto de Savia Viva se construye, se recorta o se descarta; esfuerzo: dos slices pequeños de lectura.

- **S25 · P1 · fase A** — Savia Space 0.2 y la seguridad de su canal de aprobación
  Acción: Cerrar Space 0.2 (SE-428) y seguir por modo mediado (SE-434), experiencia (SE-432), proyectos y cúpulas (SE-436) e interoperabilidad (SE-429). SE-446 S0: sonda de autoaprobación contra el servidor real; si encuentra una vía abierta, su mitigación pasa a P0. SE-443, SE-430, SE-435 y SE-439 después. SE-447 aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): se retoma solo si se reactiva.
  Entrada: Specs aprobadas; hueco WIP temporal de SE-428 (addendum ADR-002). El código vive en el repo de Space.
  Salida: Space 0.2 cerrado y el WIP vuelve a 3; informe de la sonda por vía y test permanente de que el agente no contesta su propio aviso.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: la política por herramienta presupone un canal de aprobación seguro; S22 se apoya en Space; esfuerzo: un slice cada vez dentro del hueco de Space.

- **S32 · P1 · fase A** — Terminar lo empezado
  Acción: Restos comprobados el 2026-12-25 sobre 8cf541cf0. SE-501: sin código pendiente; «Confidentiality scan (PR)» no está entre los checks requeridos de main (bash scripts/derived.sh migration-check: FAIL); el secreto CONFIDENTIALITY_HMAC_KEY ya no lo usa ningún workflow. SE-470: (AC1 y AC2) no existe la etiqueta eval-integrity (0 menciones en .github y scripts); (AC4) medido a medias, sin lecturas de holdout (spec, tabla de estado); (AC6 a AC10, enmienda propuesta) contract-test-guard.sh acepta [contract-change] en el mensaje del último cambio y solo mira Edit y Write; trace-tamper-scan.py no tiene llamador. SE-500: el registro sigue sin consolidar; consolidarlo rompe 58 casos en 16 suites que leen fragmentos o el estado anterior de la base (medido el 2026-12-25; las suites que citan la planificación salen de git grep -l -E 'planning-state|planning\.d|LOG\.d|LOG\.md|roadmap\.sh|planning-view|ROADMAP-CURRENT' 8cf541cf0 -- 'tests/*.bats'); la consolidación queda pendiente y aplazada a una PR posterior: depende de otra previa que haga que esas 16 suites lean la vista en vez de los fragmentos (hay que leer la vista antes de consolidar). SE-426: sin código pendiente; solo falta decidir la graduación.
  Entrada: Decisiones de la operadora: en SE-501, añadir el check en la protección de main; en SE-470, D1, D2 y la enmienda del 2026-12-01.
  Salida: Cada una con su resto hecho o descartado por escrito y pasada a S27.
  Necesidad: media; urgencia: media; valor: medio; desbloqueo: reduce trabajo abierto a medias; esfuerzo: SE-470 pequeño; SE-501 un ajuste en GitHub.

- **S19 · P1 · fase A** — Medir jueces y relevos antes de confiar en ellos
  Acción: SE-469 aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): sus 30 casos de golden sets en vivo no se ejecutan hasta reactivarla. SE-474: proveedor independiente opcional; la métrica de hallazgos que solo ve el segundo proveedor se mide una vez y la comparte con SE-476. SE-471 ya está en main (#1486) y pasa a S27.
  Entrada: SE-469 aparcada (DEFERRED desde 2026-11-18) y, al retomarla, después de SE-468; SE-474 sigue PROPOSED y necesita decisión de la operadora.
  Salida: Informe de concordancia con IC95 y decisión según kill criterion; decisión registrada sobre SE-474.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: da el primer dato de acierto de los tribunales que pesan en merges y separa el OK autodeclarado de lo validado; esfuerzo: SE-469 aparcada, sin esfuerzo asignado; SE-474 por decidir.

- **S28 · P1 · fase C** — Lecciones con ámbito y aprobación auténtica
  Acción: Un solo esquema de lección: SE-473 es la dueña (ámbito, evidencia, caducidad, refutación y, nuevo, tipo de acción y punto de control); SE-497 parte 2 conserva el paso a activa (recibo, firma humana verificable, rollback, ninguna cifra concede autoridad). SE-409 se reduce a retirada por desuso. SE-460 declara que su sello local es higiene, no aprobación.
  Entrada: SE-473 S0 ya aprobado: medir primero. SE-497 tiene aprobado solo S0 desde el 2026-11-23; los slices S4 a S7 de su parte 2 necesitan nueva decisión de la operadora; S1–S2 de SE-473 necesitan nueva aprobación tras S0.
  Salida: Medición de S0 publicada; esquema único decidido; una cadena de firma falsificada no activa una lección (test negativo).
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: sin esto SE-515 no pasa de orientativa; esfuerzo: S0 pequeño; SE-497 parte 2 media.

- **S29 · P1 · fase C** — Savia Viva: recall trazado y vinculación en sombra
  Acción: SE-515 S1–S2: prueba de entrega del recall, métrica marcada como no medida cuando usa valores fijos, resolvedor de aplicabilidad por metadatos en sombra y evaluación en casos reservados.
  Entrada: S24 publicada con resultado que lo justifique; S28 con el esquema decidido; cada slice de SE-515 a partir de S1 necesita su propia aprobación, según la spec.
  Salida: Ablación con y sin recall publicada (cero cambios es resultado válido); GO, NO-GO o retirada de la vinculación orientativa.
  Necesidad: media; urgencia: baja; valor: por demostrar; desbloqueo: primera evidencia de si una lección cambia una decisión; esfuerzo: slices pequeños; el experimento manda.

- **S05 · P1 · fase B** — TEE v1.1 y frontera AEK en solo lectura
  Acción: Reescribir SE-401 a TEE v1.1 como arquitectura de referencia (F0 de solo lectura); el motor de autoridad va por SE-496 y su modelo por SE-502, no por fases nuevas de SE-401. SE-386 y SE-394 quedan sustituidas (2026-11-09). Mapear issuer/EEP/evidence con L31 F0 y contrato común de tres frontends.
  Entrada: SE-396 graduada; contrato/frontera y spec aprobados; Labs máximo una línea activa.
  Salida: Mapa revisado, exclusiones y bypass explícitos, pruebas negativas READ_ONLY, contrato EEP común; namespace AEK- ya decidido.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: evita duplicar autoridad; esfuerzo: F0 L31 8-16 h estimadas; implementación aparte.

- **S06 · P1 · fase C** — Un laboratorio de conformidad y benchmark
  Acción: Unificar matriz negativa, bypass, caos, receipts y replay; baseline con trazas y selección fijadas. SE-495 y SE-503 (PROPOSED) aportan el banco de tareas reales y el verificador por proyecto. Las sondas adversariales de Savia Viva (P12, P14) se alojan aquí, sin suite paralela. SE-452 (piloto de conformidad) aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): este bloque no la incluye hasta reactivarla.
  Entrada: Gate B y corpus/contratos pinned; no ejecutar todos los experimentos Labs a la vez.
  Salida: Cero violaciones de invariantes bajo fallos en los tres frontends y cuatro niveles de replay; evidencia auditable.
  Necesidad: alta; urgencia: media; valor: alto; desbloqueo: evidencia para portabilidad y pilotos; esfuerzo: slices por frontend/invariante.

- **S30 · P1 · fase D** — Atención humana y aprobaciones contestables
  Acción: SE-458 aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar; tope y lotes de PRs en revisión sin decidir). SE-459 S1 y S3 (tarjeta), SE-492 (estado declarado, no inferido), SE-507 (latido de runs, con el digest de SE-471 leyendo del ledger) y, encima, la cola única de SE-514. SE-461 y SE-462: composición de efectos y marca de sesión. SE-463 (cobertura de supervisión) aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar).
  Entrada: Aprobación de SE-492 y SE-507 por la operadora, con escenas confirmadas (SE-505). SE-514 ya aprobada (2026-11-09): su S1 va después de S22.
  Aparcado: SE-514 S2 — bloqueada por spec retirada (SE-513); decisión de la operadora 2026-11-19: rediseñar a partir del 26-11 sobre el registro existente
  Salida: Peticiones a la persona medidas antes y después; ningún permiso inferido del silencio; cada spec con sus negativos.
  Necesidad: media; urgencia: media; valor: alto; desbloqueo: protege el recurso más escaso; SE-515 con revisión obligatoria necesita esta cola; esfuerzo: slices pequeños independientes.

- **S31 · P1 · fase D** — Vaults: de la recuperación medida al contexto gobernado
  Acción: SE-489: decidir la promoción de las rutas ya construidas y medidas (M0–M7). SE-482 queda como paraguas sin F6 ni la parte de F4 que SE-489 ya cubre; SE-486 es su F1 (admisión del conocimiento).
  Entrada: Aprobación de SE-482 y SE-486 por la operadora; evaluación privada en Labs.
  Salida: Decisión de promoción con datos; F1 con cierre seguro y pruebas negativas.
  Necesidad: media; urgencia: baja; valor: alto; desbloqueo: las lecciones y la evidencia de Savia Viva se sirven desde Vaults; esfuerzo: SE-489 decisión; SE-486 media.

- **S14 · P2 · fase D** — Higiene de contexto, instalación y operación
  Acción: SE-448 S0 y canario; SE-465 y SE-466 dependencias sin fijar y avisos OSV. SE-472 retirada el 2026-11-20 (el bucle nocturno que gobernaba no se usa). SE-464 sin dependientes: se decide al llegar; SE-506 aplazada. SE-449, SE-450 y SE-454 aparcadas (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): no se ejecutan hasta reactivarlas.
  Entrada: Specs aprobadas salvo SE-464 (PROPOSED) y SE-506 (aplazada); se ejecutan por separado, una por vez; sin hueco WIP nuevo.
  Salida: Cada slice publica su evidencia (render, tribunal, auditoría) y no activa nada por defecto sin medición.
  Necesidad: media; urgencia: baja; valor: medio; desbloqueo: reduce superficie sin bloquear otras fases; esfuerzo: slices pequeños independientes.

- **S21 · P2 · fase D** — Verificación honesta tras la revisión de Anthropic Research
  Acción: SE-476: acuerdo de jueces del mismo proveedor como correlacionado y autorrevisión fuera de la verificación. SE-477: IC, diferencia pareada y censura en comparativas. SE-479: casos imposibles dentro del alcance con control posible. SE-475 (clase del bloqueo) se hace dentro de SE-510.
  Entrada: Aprobación de SE-476, SE-477 y SE-479 por la operadora (PROPOSED); SE-475 queda absorbida por SE-510 (S26); SE-479 S3 después de SE-468 y SE-477; sin hueco WIP nuevo.
  Salida: Cada spec aprobada o descartada; las aprobadas con sus AC verificados, tests que fallan antes y pasan después, y paridad bash/TS donde aplica.
  Necesidad: media; urgencia: baja; valor: medio; desbloqueo: frena los rodeos ante bloqueos de política y evita contar como evidencia independiente lo que no lo es; SE-477 da la estadística que usan SE-469 (aparcada, DEFERRED) y SE-479; esfuerzo: cuatro specs de slices pequeñas (S); SE-475 S2 y SE-479 S2 medianas.

- **S07 · P2 · fase D** — Kernel mínimo y portabilidad
  Acción: Ablación acotada F0 revisada; SAM F5/F6; runtime/canaries comunes y coste de complejidad. Curación de skills sólo si demuestra utilidad.
  Entrada: Gate C; revisión F0 antes de F1; ninguna retirada unilateral.
  Salida: Reducción sin regresiones ni autoridad ampliada; canaries por frontend/tier y decisión de simplificación.
  Necesidad: media; urgencia: media; valor: alto; desbloqueo: reduce coste de adopción; esfuerzo: probes antes de retirar componentes.

- **S08 · P2 · fase E** — Adopción y contexto de ficheros completo
  Acción: Instalación limpia/doctor; desktop y docs; Vaults adaptativo bajo evaluación. SE-408 aparcada (DEFERRED desde 2026-11-18, propuesta pendiente de confirmar): sin trabajo hasta reactivarla. Files: serving/tus autenticado, snapshot/CAS, digest/citas/visor y lifecycle; después formatos remotos/media/email/conectores/Teams según demanda.
  Entrada: Gate D y autorización/revocación/scanner/restore de Files verificados. D08 S3 y paquetes Labs propuestos requieren aprobación; SE-289 S4 conforme ADR-002.
  Salida: Una persona ajena instala y usa un flujo seguro con citas y doctor verde; ampliar perfiles sólo tras conformance.
  Necesidad: media; urgencia: baja; valor: alto; desbloqueo: uso externo verificable; esfuerzo: un flujo de adopción y un perfil de formato cada vez.

- **S34 · P2 · fase D** — Savia Viva: un dominio con verificador externo y revalidación
  Acción: SE-515 S3–S4: una obligación comprobada por un verificador determinista en un gate existente, con el modelo instruido para ignorarla, y revalidación si cambian política, recurso o época de STOP entre el plan y el efecto.
  Entrada: S29 con GO; S23 con SE-498 implementada en la ruta piloto (el libro de efectos está retirado: SE-515 S3–S4 queda aparcada por decisión de la operadora); S28 con aprobación auténtica disponible.
  Aparcado: SE-515 S3–S4 — bloqueada por spec retirada (SE-493); decisión de la operadora 2026-11-19: rediseñar a partir del 26-11 sobre el registro existente
  Salida: El efecto inválido se bloquea en la ruta cubierta aunque el modelo ignore la lección; garantía declarada por ruta; canario con retirada.
  Necesidad: condicionada; urgencia: baja; valor: por demostrar; desbloqueo: convierte una lección en garantía comprobable, o lo descarta con datos; esfuerzo: un dominio; medio.

- **S09 · P3 · fase F** — Piloto acotado y evidencia de valor
  Acción: AEK/AEOS en shadow antes de efectos; medir calidad, coste y atención humana; reevaluaciones Labs y prospectiva con decisiones reales. Hipótesis opcional del piloto (propuesta externa SE-516 del 2026-11-09, evaluada como solape y sin ID): comparar, dentro del mismo techo de autoridad y sobre clases de trabajo de efecto equivalente, la supervisión actual con una variante de más verificación automática; vector calidad verificada/coste observado/tiempo/riesgo, y atención humana solo si hay observación consentida; salida KEEP_BASELINE, MORE_EVIDENCE, RECOMMEND_REVIEW o NO_GO. Una recomendación no concede ni cambia permisos.
  Entrada: Gates A-E; un piloto y una línea Labs; consentimiento, target/verifier/recovery/stop y autoridad específica. Para la hipótesis de supervisión: SE-515 S1 publicada (ablación P10), SE-477 aprobada o su equivalente en el informe, y una fuente de atención con consentimiento; si faltan, la hipótesis se queda en NO_GO documental.
  Salida: Resultado positivo o negativo trazable y decisión de mantener/simplificar; sin claim de ROI con datos sintéticos. Si la hipótesis se ensayó: informe con IC pareado y censura, dos clases de trabajo como máximo, o su cierre NO_GO por falta de fuentes; sin ROI con datos sintéticos ni elección de modalidad que exija un permiso inexistente.
  Necesidad: condicionada; urgencia: baja; valor: por demostrar; desbloqueo: justifica expansión futura; esfuerzo: presupuesto/corpus por piloto.

## Iniciativas aprobadas o en curso

Integrada en main no significa graduada; delivery no sustituye completion y revisión humana.

- SE-376 [IMPLEMENTING] Quality Debt Burn-down — evidencia: 2026-09-27: el 133→48 de #1097 era inflado (121 tests de presencia en #1097 y 5 en #1100, score 23; 130 skills marcadas stable sin evidencia). Criterio endurecido: Calibrated exige test certificado >=80. Deuda real 128/137 (incluye 3 skills GRC de #1142); vuelta a wave 0 (baseline 133). Objetivo final 0 o excepciones aprobadas pendiente.
- SE-392 [APPROVED] Runtime común de Savia para Codex y OpenCode — evidencia: Spec persistida; equivalencia funcional y E2E aún no demostradas.
- SE-396 [IMPLEMENTING] Harness operational integrity & verifiable substitution — evidencia: PRs #1112/#1113/#1122/#1129/#1130/#1131/#1132/#1133/#1135 mergeadas. H02/H10/A01b/A01c: autoridad previa al executor, composición aislada y sustitución operacional Codex/OpenCode. Auditoría AC local: docs/evidence/SE-396-closure-review-20260924.md; 127 tests dual-cli, 18 de planificación y gate canónico previo 6/6. Doctor nativo permanece DEGRADED_SAFE; recibo A01c requiere revisión de procedencia. Actualización 2026-09-30: #1183 integrado (5b03a196), canaries de sesión y validación de recibo implementados, sin ejecución real. Informe delta: docs/evidence/SE-396-closure-review-20260928.md.
- SE-398 [APPROVED] Savia Desktop Runtime & Surface Support — evidencia: docs/specs/SE-398-f0-desktop-runtime-discovery.md
- SE-399 [APPROVED] Savia Visual Installer & Environment Bootstrap — evidencia: docs/specs/SE-399-f0-installer-discovery.md
- SE-400 [APPROVED] Model-Agnostic Savia Ablation & Minimal Sufficient Kernel — evidencia: docs/specs/SE-400-f0-model-agnostic-ablation-inventory.md
- SE-401 [APPROVED] Intent-to-Effect Execution Architecture (I2E) — evidencia: docs/specs/SE-401-intent-to-effect-execution-architecture.spec.md
- SE-409 [APPROVED] Bucle experiencia → skill con curación y retirada — evidencia: docs/specs/SE-409-experience-to-skill-loop.spec.md
- SE-426 [IMPLEMENTING] Firma de confidencialidad con secreto de CI y HMAC siempre verificado — evidencia: docs/specs/SE-426-confidentiality-hmac-ci-key.spec.md
- SE-428 [IMPLEMENTING] Savia Space como sustituto de OpenCode, con OpenCode como motor — evidencia: docs/specs/SE-428-savia-space-orchestrator-opencode-engine.spec.md
- SE-429 [APPROVED] Savia Space interoperable: API con JWT y OpenAPI, MCP y A2A — evidencia: docs/specs/SE-429-savia-space-interop-api-mcp-a2a.spec.md
- SE-430 [APPROVED] Savia Space Mobile: cliente Android de Savia Space — evidencia: docs/specs/SE-430-savia-space-mobile.spec.md
- SE-431 [APPROVED] Savia Soul: la Savia proactiva dentro de Savia Space — evidencia: docs/specs/SE-431-savia-soul.spec.md
- SE-432 [APPROVED] Savia Space: escritorio infinito y experiencia — evidencia: docs/specs/SE-432-savia-space-infinite-desktop-experience.spec.md
- SE-433 [APPROVED] merge-sprint: merges autónomos bajo autorización humana previa — evidencia: docs/specs/SE-433-merge-sprint.spec.md
- SE-434 [APPROVED] Savia Space: modo mediado con sandbox propio como frontera — evidencia: docs/specs/SE-434-savia-space-mediated-sandbox.spec.md
- SE-435 [APPROVED] Savia Space: distribución agnóstica (paquetes nativos y savia-space setup) — evidencia: docs/specs/SE-435-savia-space-distribution.spec.md
- SE-436 [APPROVED] Savia Space: proyectos y cúpulas desde Space — evidencia: docs/specs/SE-436-savia-space-projects-and-domes.spec.md
- SE-439 [APPROVED] Savia Space: sesión gráfica agéntica sobre Linux — evidencia: docs/specs/SE-439-savia-space-agentic-session.spec.md
- SE-443 [APPROVED] Gobierno de conectores MCP: malware de paquetes, secretos tipados, importación, política por herramienta y doctrina de diseño — evidencia: docs/specs/SE-443-mcp-connector-governance.spec.md
- SE-446 [APPROVED] Canal de aprobación inalcanzable para el agente: prueba de autoaprobación y mitigación — evidencia: docs/specs/SE-446-approval-channel-agent-unreachable.spec.md
- SE-448 [APPROVED] Fuga por salida de contenido externo: token canario, lista de destinos de URL e ID estable de hallazgos — evidencia: docs/specs/SE-448-external-content-leak-canary-urls.spec.md
- SE-453 [APPROVED] Contrato de resultado de los gates: limpio, hallazgos y desconocido — evidencia: docs/specs/SE-453-gate-result-contract.spec.md
- SE-465 [APPROVED] Dependencias de instalación sin fijar: imágenes, instaladores remotos, npm y pip — evidencia: docs/specs/SE-465-pinned-install-dependencies.spec.md
- SE-466 [APPROVED] 214 avisos OSV en los lockfiles y una auditoría de CI que no puede fallar — evidencia: docs/specs/SE-466-dependency-vulnerability-triage.spec.md
- SE-459 [APPROVED] Aprobaciones contestables: tarjeta de aprobación en lenguaje llano — evidencia: docs/specs/SE-459-contestable-approval-card.spec.md
- SE-460 [APPROVED] Reactivación revalidada: automatizaciones y memoria con vigencia, procedencia y autoridad — evidencia: docs/specs/SE-460-revalidated-reactivation-context.spec.md
- SE-461 [APPROVED] Composición de efectos: combinaciones prohibidas en contratos de Yema y pruebas negativas — evidencia: docs/specs/SE-461-effect-composition-contracts.spec.md
- SE-462 [APPROVED] Leer no implica poder retransmitir: marca de sesión tras leer una cúpula N2+ — evidencia: docs/specs/SE-462-read-is-not-relay.spec.md
- SE-468 [APPROVED] El gate de evals debe poder fallar — evidencia: docs/specs/SE-468-honest-evals-gate.spec.md
- SE-470 [APPROVED] Integridad de los artefactos de evaluación — evidencia: docs/specs/SE-470-eval-artifact-integrity.spec.md
- SE-473 [APPROVED] Lecciones contrastables: ámbito, evidencia, revalidación y refutación — evidencia: docs/specs/SE-473-contestable-lessons.spec.md
- SE-484 [APPROVED] Onboarding adaptativo: Savia se configura para cualquier persona — evidencia: docs/specs/SE-484-adaptive-onboarding.spec.md
- SE-488 [IMPLEMENTING] Aprobaciones por fusión de PR (operación solo móvil) — evidencia: docs/specs/SE-488-approvals-by-pr-merge.spec.md
- SE-489 [APPROVED] Vaults: recuperación adaptativa construida y medida (estructura, grafo, reranker, router y cuantización) — evidencia: docs/specs/SE-489-vaults-adaptive-retrieval-empirical.spec.md
- SE-490 [APPROVED] Soul Continuidad v1: gemelo operativo en el portátil de trabajo, de solo lectura y con comunicación bidireccional — evidencia: docs/specs/SE-490-soul-continuity-work-laptop.spec.md
- SE-496 [APPROVED] Ontología operativa gobernada: la autoridad vive fuera del modelo — evidencia: docs/specs/SE-496-governed-operational-ontology-authority.spec.md
- SE-500 [APPROVED] Merge-sprint sin realineación manual: fragmentos de planificación, integración en línea y plan ordenado — evidencia: docs/specs/SE-500-merge-sprint-sin-realineacion.spec.md
- SE-497 [APPROVED] Conocimiento vinculado a código con deriva, y aprendizaje sin autoautoridad (aprobado solo S0) — evidencia: docs/specs/SE-497-code-linked-knowledge-drift-and-learning-without-self-authority.spec.md
- SE-498 [APPROVED] STOP global y revocación entre ejecutores — evidencia: docs/specs/SE-498-global-stop-cross-executor-revocation.spec.md
- SE-501 [APPROVED] Derivados fuera de las PR: firma de confidencialidad, SAM y manifiesto de reglas generados en main — evidencia: docs/specs/SE-501-derivados-fuera-de-las-pr.spec.md
- SE-504 [APPROVED] Savia usable: una app como la de Claude o ChatGPT, conectada a Soul y Space — evidencia: docs/specs/SE-504-savia-usable-conversacion-documentos-contexto.spec.md
- SE-505 [APPROVED] Puerta de comprensión: escenas confirmadas antes de la spec, prototipo antes del código — evidencia: docs/specs/SE-505-puerta-de-comprension.spec.md
- SE-508 [APPROVED] Guard previo para tools MCP con escritura y para WebFetch — evidencia: docs/specs/SE-508-mcp-webfetch-pretooluse-guard.spec.md
- SE-510 [APPROVED] Guardas sin bloqueos falsos y un despachador por evento — evidencia: docs/specs/SE-510-guardas-sin-bloqueos-falsos-despachador.spec.md
- SE-511 [IMPLEMENTING] Contexto fijo por turno a la mitad o menos — evidencia: docs/specs/SE-511-contexto-fijo-por-turno-a-la-mitad.spec.md
- SE-512 [APPROVED] Grant de política para el sprint nocturno — evidencia: docs/specs/SE-512-grant-de-politica-nocturno.spec.md
- SE-514 [APPROVED] Atención humana: una sola cola de preguntas, con su porqué — evidencia: docs/specs/SE-514-atencion-humana-cola-unica.spec.md
- SE-515 [APPROVED] Aprendizaje aplicado: de la lección recuperada a la obligación comprobada — evidencia: docs/specs/SE-515-aprendizaje-aplicado-obligacion-comprobada.spec.md
- SE-517 [APPROVED] Motor de Space con suscripción ChatGPT (OAuth) — evidencia: docs/specs/SE-517-space-motor-suscripcion-chatgpt-oauth.spec.md
- SE-518 [APPROVED] Pulse: el latido de la planta de trabajo — evidencia: docs/specs/SE-518-pulse-latido.spec.md
- SE-527 [APPROVED] Recorte de agentes sobrantes (14 de 90, en cuatro slices) — evidencia: docs/specs/SE-527-recorte-de-agentes-sobrantes.spec.md
- SE-528 [APPROVED] Tres arreglos de seguridad: web, puente y cúpulas — evidencia: docs/specs/SE-528-seguridad-web-puente-cupulas.spec.md
- SE-530 [APPROVED] Hecho verificado: ningún trabajo se da por bueno por su propia palabra — evidencia: docs/specs/SE-530-hecho-verificado.spec.md
- SE-531 [APPROVED] Ficha de harness ejecutable: capacidades del runtime y supervisión del proceso hijo — evidencia: docs/specs/SE-531-ficha-de-harness-ejecutable.spec.md
- SE-532 [APPROVED] Catálogo de agentes con esquema, referencias comprobadas y retirada explícita (3 slices) — evidencia: docs/specs/SE-532-catalogo-de-agentes-con-esquema-y-retirada.spec.md
- SE-535 [APPROVED] Entrada de skills externas: retirar la integración externa sin uso, las órdenes de marketplace sin implementación y un guion de experimentos sin consumidor; puerta en reserva (3 slices) — evidencia: docs/specs/SE-535-puerta-de-entrada-de-skills-externas.spec.md
- SE-537 [APPROVED] Sonora conversa con la sesión de Claude de Savia (S0 + 3 slices) — evidencia: docs/specs/SE-537-sonora-conversa-con-la-sesion-de-claude.spec.md
- SE-538 [APPROVED] Avatar 2D elegible y desactivable en Sonora (S0 + 2 slices) — evidencia: docs/specs/SE-538-sonora-avatar-2d-elegible.spec.md
- SE-539 [APPROVED] Guías web modernas para el agente de front, en copia fija y sin código (2 slices) — evidencia: docs/specs/SE-539-guias-web-modernas-para-el-agente-de-front.spec.md
- SE-556 [APPROVED] Cola de fusiones medida: espera, repeticiones de CI y puestas al día antes y después de la cadencia de 6 PR al día — evidencia: docs/propuestas/SE-556-cola-de-fusiones-medida.md
- SE-557 [APPROVED] Coste por cadena con procedencia: recibo mínimo y experimento prerregistrado de modelos — evidencia: docs/propuestas/SE-557-coste-por-cadena-con-procedencia.md
- SE-559 [APPROVED] Detección de Pulse medida y fallos de parada probados — evidencia: docs/propuestas/SE-559-deteccion-de-pulse-medida-y-fallos-de-parada-probados.md
- SE-560 [APPROVED] Golden set de revisoras: hallazgos P0/P1 congelados como casos y un harness que mide cada cambio de modelo o de prompt — evidencia: docs/propuestas/SE-560-golden-set-de-revisoras.md
- SE-576 [APPROVED] Cortex como memoria de Savia — evidencia: docs/specs/SE-576-cortex-memoria-de-savia.spec.md
