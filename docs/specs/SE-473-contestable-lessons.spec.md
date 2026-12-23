---
status: APPROVED
approved_at: 2026-10-27
approved_by: "operadora, AskUserQuestion 2026-10-27 (alcance aprobado: solo S0 (medición; puede cerrar la spec))"
priority: P2
developer_type: agent-single
created: 2026-10-26
author: Savia
phase: D
risk: L2
related_specs: [SCL-001, SCL-003, SCL-010, SE-352, SE-366, SE-409, SE-454, SE-456, SE-449]
origin: síntesis de una tesis sobre arquitectura neuro-simbólica; diseño en el repo de investigación privado
---

# SE-473 — Lecciones contrastables: ámbito, evidencia, revalidación y refutación

> **Alcance de la aprobación (2026-10-27)**: solo S0 (medición). S1 y S2 no están aprobados aunque el status sea
> `APPROVED`; requieren una aprobación nueva de la operadora tras el informe de S0, y no se ejecutan si S0 cierra la spec (AC2).

## Problema

Savia captura lecciones y las promueve con revisión humana (SCL-001: capturar → `INFERRED` → canary →
`human_authored`). Eso impide que el aprendizaje se autoautorice, pero no impide que una lección **deje de ser cierta** y
siga influyendo:

- Ninguna lección declara **dónde vale** (dominio, proyecto, frontend, versión de herramientas, periodo). Una lección
  aprendida con un frontend se aplica igual a otro.
- Ninguna declara **qué la refutaría** ni enlaza los casos que la sostienen.
- La caducidad está anunciada y no aplicada: `scripts/lesson-pipeline.sh:20` declara `MAX_LESSON_AGE_DAYS=90` y la
  variable no se usa en ningún otro sitio de `scripts/`.
- La retirada que existe es por desuso (SE-409) o por conflicto entre instancias (SCL-010), no por refutación.

Memoria (registrar y recuperar) no es aprendizaje (generalización contrastada, con ámbito y revocable).

## Valor y evidencia

- Evidencia propia: la de arriba (lectura de specs y script, 2026-10-26). **No medido todavía** cuántas lecciones activas
  son falsas o están fuera de ámbito: eso es S0, y S0 puede cerrar la spec.
- Evidencia externa de que las reglas inducidas no garantizan robustez fuera de muestra: DFORL (Gao et al., *Artificial
  Intelligence* 2024; reprint IJCAI 2024) y Propper (TPLP 2024) motivan su trabajo en la fragilidad de la inducción ante
  ruido. La misma fragilidad aplica a lecciones escritas por un LLM a partir de un solo episodio.
- Coste bajo: campos opcionales y un verificador; sin motor lógico nuevo.

## Alcance

| Slice | Tamaño | Entrega |
|---|---|---|
| S0 — medición | S | Inventario de almacenes de lecciones (lesson-pipeline, instintos, cúpula de lecciones, entradas `INFERRED`). Script de solo lectura que cuenta, por almacén, lecciones activas con y sin ámbito, evidencia enlazada y fecha. Muestra de 10 al azar con búsqueda manual de un contraejemplo en el historial. Informe sin datos personales. |
| S1 — esquema y verificador | S | Campos opcionales: `scope` (mapa de dimensiones), `evidence_refs` (≥ 1 enlace a caso), `review_by` (fecha), `refuted_by` (refs a contraejemplos). Verificador que **informa** (no bloquea) lecciones activas sin `scope`/`evidence_refs` o con `review_by` vencido. La caducidad de `lesson-pipeline.sh` se aplica con test o se elimina la variable: no queda configuración muerta. |
| S2 — refutación | M | Registrar un contraejemplo (`refuted_by`) degrada la lección a `INFERRED` y la excluye del recall operativo (SCL-003) hasta revisión humana. Nunca borra: deja rastro compatible con `supersedes` de SE-366. |

## Fuera de alcance

- Inducción automática de lecciones (ILP, Popper): sin negativos fiables en volumen no hay sobre qué trabajar.
- Calibrar la `confidence` de los instintos.
- Migración retroactiva obligatoria: los campos son opcionales.
- Cambiar la semántica `INFERRED`/`human_authored`.

## Criterios de aceptación

| AC | Verificación |
|---|---|
| AC1 (S0) | El script de medición es reproducible (misma entrada, misma salida) y da por almacén el % de lecciones activas sin `scope`, sin evidencia y sin fecha. |
| AC2 (S0, kill) | Si ≥ 80 % de las lecciones activas ya tiene ámbito y evidencia **y** 0 de 10 de la muestra tiene contraejemplo, S1–S2 no se hacen y se registra el descarte. |
| AC3 (S1) | Test que falla antes: una lección activa con `review_by` vencido aparece en el informe del verificador; negativo: una con `review_by` futuro no aparece. |
| AC4 (S1) | La caducidad de `lesson-pipeline.sh` aplicada con test, o la variable eliminada. |
| AC5 (S2) | Test: añadir `refuted_by` a una lección `human_authored` la devuelve a `INFERRED` y deja de salir en recall; negativo: una sin `refuted_by` sigue saliendo. |
| AC6 (S2, frontera de autoridad) | Test negativo de que ninguna operación de este flujo escribe en contratos, grants, capabilities ni reglas canónicas (línea de SE-454). Un contraejemplo nunca promueve: solo degrada. |
| AC7 | `capability-entropy.py --check` PASS: se extienden scripts existentes, sin skills ni comandos nuevos. |

## Riesgos

- Burocracia: campos que nadie rellena. Mitigación: opcionales, el verificador informa sin bloquear y AC2 permite matar
  la spec.
- Un contraejemplo falso degrada una lección buena. Mitigación: la degradación vuelve a revisión humana y no borra.

## Esfuerzo

S0 S, S1 S, S2 M.

## Decisiones pendientes de la operadora

- **D1**: aplicar la caducidad por edad de `lesson-pipeline.sh` o eliminar la variable (propuesta: decidir con el dato de
  S0).
- **D2**: si `refuted_by` admite referencias a informes con estado epistémico `rejected` (delta de SE-449) (propuesta: sí,
  cuando SE-449 lo incorpore).

## Referencias cruzadas

SCL-001 (bucle de aprendizaje), SCL-003 (recall operativo), SCL-010 (reconciliación), SE-352 (procedencia), SE-366
(bitemporal, `supersedes`), SE-409 (retirada por desuso), SE-454 (invariantes negativos), SE-456 (tests no vacuos),
SE-449 (estado epistémico).

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| `scripts/lesson-pipeline.sh` y verificador | scripts invocados por skills de memoria | los mismos |
| Recall operativo (SCL-003) | lectura de almacenes desde el script | la misma |

### Verification protocol

- [ ] Los tests corren sin frontend.
- [ ] Sin hooks nuevos.
- [ ] El recall filtrado se comprueba desde los dos frontends con la misma lección de fixture.

### Portability classification

- [x] **PURE_BASH**: scripts y ficheros de lecciones; ningún binding de frontend.

## Enmienda propuesta 2026-11-09 (repriorización tras Savia Viva R6)

> Propuesta en la misma PR que SE-513, SE-514 y SE-515. No cambia el estado de esta spec; vale cuando la operadora fusione la PR.

- **Esta spec es la dueña del esquema de la lección**: ámbito con sus dimensiones, evidencia, caducidad y refutación. SE-497 R7 pide casi los mismos campos con otros nombres (`evidence` y `expires_at` frente a `evidence_refs` y `review_by`); debe referenciar este esquema y añadir solo `regression_test` y `confidence`.
- **Nueva dimensión que S1 debe incluir**: tipo de acción y punto de control al que aplica la lección. Sin ella SE-515 no puede decidir aplicabilidad por metadatos y recae en similitud.
- **Contraejemplos**: `refuted_by` se conserva; una lección refutada no se borra y no bloquea.
- S1 pasa a ser entrada de SE-515 S2.

## Enmienda 2026-11-28 (aprobada 2026-12-03 por la operadora)

> No cambia el estado de esta spec (APPROVED, alcance solo S0) ni sus AC aprobados. Los AC nuevos son de S1 y S2, que siguen sin aprobar: la operadora aprobó esta enmienda el 2026-12-03, y los AC entran en vigor cuando apruebe esos slices. S2 no se reescribe hasta entonces.

**Motivo de la versión:** decisión humana — 2026-12-03, la operadora, a la pregunta «¿Apruebas las enmiendas de criterios de #1700, con las decisiones de arriba?»: «Aprobar las cuatro»; y sobre D3 y D5: «Añadir el dato» y «A: conservar autoría». Origen del contenido (dato nuevo, ya declarado en la versión anterior): los cuatro planos y el espejo estabilidad/plasticidad vienen de EDOA TC06/TC07 (documento privado de la operadora), que la versión anterior no citaba. La aprobación consta ahora con su cita literal (arriba).

**Cuatro planos.** Una lección tiene cuatro propiedades que no se deducen unas de otras: si es cierta (plano epistémico: `scope`, `evidence_refs`, `refuted_by`), quién la autorizó (plano normativo: `human_authored`, revisión), si actúa (plano operativo: sale o no en recall) y si es un cambio candidato (plano evolutivo: `INFERRED`, canary). Una lección cierta no queda autorizada por serlo; una autorizada no queda certificada como cierta. AC5 (S2) contradice hoy esta independencia: ver D5.

**Espejo estabilidad/plasticidad.** Un sistema que rechaza todo parece seguro y no aprende; uno que acepta todo aprende basura. Se miden los dos lados a la vez y se informan por separado, nunca como una sola cifra.

| AC | Verificación |
|---|---|
| AC8 (S2, planos) | Test: refutar una lección `human_authored` cambia su plano epistémico (`refuted_by` poblado) y su efecto (sale de recall), pero conserva el registro de quién la autorizó y cuándo. Quitar `refuted_by` no la vuelve a activar: reactivarla exige revisión humana (plano normativo), no basta con que desaparezca el contraejemplo. |
| AC9 (S1, planos) | El informe del verificador da en columnas separadas el estado epistémico (ámbito, evidencia, vigencia), el normativo (`INFERRED`/`human_authored`) y el operativo (en recall o no). Ninguna columna se calcula a partir de otra, salvo la derivación de AC5 (refutar devuelve a `INFERRED`) mientras D5 no se decida. |
| AC10 (S2, espejo) | Fixture con lecciones válidas y lecciones con contraejemplo verificado. El informe da por separado (a) estabilidad: lecciones con contraejemplo que siguen saliendo en recall (debe ser 0) y (b) plasticidad: lecciones a las que se registró evidencia válida nueva —refutación o ampliación de ámbito— y no cambiaron de estado (debe ser 0). Test negativo: una implementación que no degrada nada falla (b) aunque pase (a); una que degrada todo falla el caso de lección válida sin contraejemplo. |

**DECISION D3 (decidida 2026-12-03 por la operadora: «Añadir el dato»).** El criterio de cierre AC2 de S0 (aprobado) mide un solo lado: lecciones sin ámbito o con contraejemplo. No se cambia aquí. Decidido: el informe de S0 añade, solo como dato, cuántas lecciones activas se actualizaron alguna vez tras evidencia nueva (lado de plasticidad), sin tocar el umbral de AC2.

**DECISION D5 (decidida 2026-12-03 por la operadora: «A: conservar autoría»; elegida la opción A).** AC5 (S2) hace que `refuted_by` (plano epistémico) devuelva una lección `human_authored` a `INFERRED` (plano normativo): es la derivación que los cuatro planos excluyen y choca con AC8, que conserva el registro de quién la autorizó. Opción A: S2 deja de tocar `INFERRED`/`human_authored`; refutar puebla `refuted_by` y saca la lección de recall, y reactivarla exige revisión humana (AC8); AC5 se reescribe así al aprobar S2. A favor: planos independientes y autoría intacta. En contra: el registro normativo dice `human_authored` de una lección refutada y quien lea solo ese campo se equivoca. Opción B: se mantiene AC5 y AC9 declara esa única derivación. A favor: S2 queda como estaba escrita y un solo campo basta para saber si la lección vale. En contra: se pierde la independencia que esta enmienda propone. Decidido: opción A. AC5 se reescribe según la opción A al aprobar S2; S2 no se reescribe ahora porque no está aprobada. Mientras tanto, AC9 conserva su salvedad sobre la derivación de AC5.

## Evidencia de S0 (2026-12-23)

> Anotación; no cambia el estado ni el alcance. Las cifras medidas quedan fuera del repo público.

| AC | Evidencia |
|---|---|
| AC1 | `scripts/lesson-pipeline.sh measure` (`scripts/lib/lesson_measure.py`), `tests/test-lesson-measure.bats`: porcentajes por almacén, salida idéntica con la misma entrada, almacén ausente o ilegible nunca cuenta como favorable. |
| AC2 | Evaluada en informe privado (2026-11-14 y 2026-12-23); la muestra manual de contraejemplos está incompleta: noviembre revisó solo parte de las activas y no se repitió. La spec no se cierra porque ya falla la condición del 80 %. La decisión sobre S1 y S2 es de la operadora. |
| D3 | El mismo script cuenta las activas cuyo `evidence_hash`, `evidence_refs`, `refuted_by` o sección `## Evidencia` cambió en el historial git; con historial incompleto cuentan como sin historial. No mide la evidencia registrada como otra lección (el generador crea una por cada `evidence_hash`), así que un 0 no prueba que no haya habido evidencia nueva. |
| AC7 | Subcomando de un script existente; `capability-entropy.py --check` PASS. |
| AC3-AC6, AC8-AC10 | Sin hacer: S1 y S2 no aprobados. |
