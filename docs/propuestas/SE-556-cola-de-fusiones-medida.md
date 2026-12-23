---
id: SE-556
title: "SE-556 — Cola de fusiones medida: espera, repeticiones de CI y puestas al día, antes y después de la cadencia de 6 PR al día"
status: APPROVED
priority: P0
developer_type: agent-single
created: 2026-12-07
author: Savia
phase: A
risk: L1
human_surface: false
related_specs: [SE-433, SE-488, SE-512, SE-362]
origin: "Propuesta externa de la operadora, 2026-12-07, analizada el mismo día. Decisión de la operadora por pregunta interactiva el 2026-12-07: medir la cola real de fusiones antes de cambiar nada más. Solo spec, sin implementar."
timeline:
  - from: "2026-12-07"
    learned: "2026-12-07"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-07"
  - from: "2026-12-09"
    learned: "2026-12-09"
    value: "APPROVED"
    source: "operadora, decisión por pregunta interactiva a la orquestadora, 2026-12-09"
---
# SE-556 — Cola de fusiones medida

> **Estado: APPROVED (2026-12-09). Implementación S0 en curso.** Es una medición y un informe. No añade código de producto, no cambia ningún guion de fusión y no decide nada por sí sola.

## Problema

Las fusiones son hoy el cuello de botella declarado de la operadora: la cola de fusión va antes que cualquier otra cosa en la cola de sesiones. Se han tomado decisiones para aliviarlo (la cadencia de 6 PR al día desde el 2026-12-01, la delegación de fusiones rutinarias, la aprobación por fusión), pero ninguna se ha contrastado con una medida publicada:

- No hay cifra de cuánto espera una PR desde que está lista hasta que se fusiona.
- No hay cifra de cuántas veces se repite la CI por PR, ni de cuántas veces una PR tiene que ponerse al día con `main` por un choque con la anterior.
- No se sabe si la cadencia de 6 PR al día redujo esas cifras, las dejó igual o las empeoró.

Una propuesta externa de la operadora (2026-12-07) insiste en el mismo punto: antes de construir nada sobre la cola, medir la cola real y no un modelo. Sus cifras salían de una simulación con llegadas uniformes; Savia tiene semanas de datos reales y no los ha usado.

## Alcance S0 (el único alcance de esta spec)

Una medición reproducible y un informe. Sin código nuevo de producto.

Fuentes, de solo lectura:

- **Datos de GitHub:** PR fusionadas y cerradas (hora de paso a «lista para revisión», comprobaciones de CI con sus ejecuciones por commit, hora de fusión, eventos de actualización de la rama).
- **Registro local de fusiones** de la instalación (los ficheros por día del registro del sprint de fusiones). Es estado operativo privado: se lee en local y no se copia al repositorio.

Métricas por PR, calculadas con un único guion archivado (parámetros, no rutas fijas):

1. **Espera de fusión:** tiempo entre «lista» y «fusionada». Con la PR cerrada sin fusionar, se cuenta aparte.
2. **Repeticiones de CI:** número de ejecuciones de la misma comprobación sobre la misma PR menos uno, separando las causadas por un commit nuevo de las repeticiones sin commit (relanzamientos).
3. **Puestas al día con `main`:** número de veces que la rama se actualizó con `main` antes de fusionarse.

Ventanas: antes y después del **2026-12-01** (inicio de la cadencia de 6 PR al día). Cada ventana declara su denominador (PR incluidas y excluidas, con motivo) y su fecha de corte. Se informan mediana, p90 y n; nunca solo la media.

Salida: un informe de Labs con PR en borrador que fusiona la operadora. El informe público, si lo hay, contiene solo agregados.

## Consumidor

- El cuello de botella de fusiones: la sesión de cola «Fusiones sin cuello de botella» usa la medida como entrada y como criterio de salida (la espera y las repeticiones se miden antes y después).
- La delegación de fusiones rutinarias (la PR de gobernanza de SE-362 tier 4 no núcleo, #1787) y la aprobación por fusión (SE-488): la medida dice si dejar de intervenir en las rutinarias cambia la espera.

Sin consumidor confirmado al terminar S0, la spec se cierra sin construir nada.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Cada cifra del informe se recalcula idéntica ejecutando el guion archivado sobre las mismas fuentes y el mismo corte.
- **AC-2.** El informe declara, para cada métrica y ventana: denominador, exclusiones con motivo, fecha de corte y n.
- **AC-3.** El informe da mediana y p90 por ventana, y la diferencia entre ventanas con su n; si n es menor de 10 en una ventana, la comparación se declara «inconcluyente».
- **AC-4.** Las repeticiones de CI separan «por commit nuevo» de «relanzamiento sin commit».

Casos negativos:

- **AC-5.** Con el registro local ausente, vacío o ilegible, el guion devuelve «sin datos» para lo que dependa de él y sigue con GitHub; nunca devuelve cero.
- **AC-6.** Una PR sin hora de «lista» registrada no entra en la métrica de espera (se cuenta como excluida con motivo), no se estima.
- **AC-7.** Ninguna cifra individual de personas ni de PR concretas aparece en el informe público; solo agregados.
- **AC-8.** Ningún fichero versionado contiene rutas de la máquina, nombres de persona ni contenido del registro local (control de confidencialidad).
- **AC-9.** El guion no escribe en GitHub, no relanza CI y no modifica el registro local (prueba: el árbol de entrada queda byte a byte igual).
- **AC-10.** El informe no atribuye causa a la cadencia: una diferencia entre ventanas se presenta como asociación, con las variables que cambiaron a la vez (volumen de PR, tamaño, entrada de la delegación).

## Evidencia por criterio (S0, 2026-12-23)

Guion: `scripts/merge-queue-measure.py`. Tests: `tests/python/test_merge_queue_{measure,fetch,ledger}.py`. La evidencia es de tests con entradas sintéticas; el informe de Labs sigue pendiente, así que la spec no está implementada.

| Criterio | Evidencia |
|---|---|
| AC-1 | `test_ac1_reproducible`; `test_events_after_as_of_are_ignored` (el registro crece y el corte no cambia) |
| AC-2 | `test_ac2_denominator_exclusions_cutoff_n` |
| AC-3 | `test_ac3_median_p90_and_inconclusive`, `test_p90_nearest_rank` |
| AC-4 | `test_ac4_ci_commit_vs_relaunch`, `test_p2_1_relaunch_is_per_check_not_summed` |
| AC-5 | `test_ac5_registry_missing_empty_unreadable`, `test_no_registry_is_no_data_never_zero`, `test_corrupt_line_makes_the_count_no_data` |
| AC-6 | `test_ac6_no_ready_is_excluded_not_estimated`, `test_ac6_no_ready_event_is_not_replaced_by_created_at` |
| AC-7 | `test_ac7_ac8_public_report_has_no_individual_or_private_data`, `test_report_has_no_pr_numbers_and_declares_the_source` |
| AC-8 | Entradas y salidas fuera del repositorio; el test anterior comprueba el guion y el informe |
| AC-9 | `test_ac9_inputs_untouched_and_no_writes` |
| AC-10 | `test_ac10_association_not_cause` |

Pendiente: informe de Labs con PR en borrador que fusiona la operadora, y decidir el consumidor (sin consumidor confirmado, la spec se cierra sin construir nada).

## Esfuerzo

S. Una tarde de lectura de datos y un informe; sin código de producto.

## Riesgos

- **Datos privados.** El registro local es N3. Mitigación: se lee en local y solo salen agregados (AC-7, AC-8).
- **Confundir asociación con causa.** Antes y después del 2026-12-01 cambiaron más cosas que la cadencia. Mitigación: AC-10.
- **Ventana corta.** Tras el 2026-12-01 hay pocos días. Mitigación: n visible e «inconcluyente» cuando no alcanza (AC-3); se repite cuando haya más datos.
- **Medir lo que ya está resuelto por otro lado.** Si la delegación de fusiones rutinarias se completa antes, la medida «antes» sigue valiendo como línea base; la «después» se repite con la ventana nueva.

## Fuera de alcance

- Cambiar guiones de fusión, la cadencia, la CI o la delegación.
- Un servicio, un panel o una API de métricas de la cola.
- Evaluar personas: ninguna métrica se agrupa por persona.
- Modelos o simulaciones de la cola: solo datos reales.

## Dependencias y relación

- No bloquea ni depende de la delegación de fusiones (#1787) ni de SE-488; las informa.
- Reutiliza el registro del sprint de fusiones de SE-433 y no crea otro.
- No toca a una persona ni su interfaz: no necesita escenas ni prototipo (SE-505).
