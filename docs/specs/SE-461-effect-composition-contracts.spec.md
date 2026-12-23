---
status: APPROVED
approved_at: 2026-10-27
approved_by: "operadora, AskUserQuestion 2026-10-27"
priority: P1
developer_type: agent-single
created: 2026-10-23
author: Savia
phase: D
risk: L3
related_specs: [SE-454, SE-434, SE-436, SE-401]
origin: investigación de arquitectura agéntica 2026-09-25 a 2026-10-23 (entradas 12 y 27)
timeline:
  - from: "2026-10-23"
    learned: "2026-10-23"
    value: "PROPOSED"
    source: "spec-lifecycle:auto"
---
# SE-461 — Composición de efectos: combinaciones prohibidas en contratos de Yema y pruebas negativas

## Problema

Yema (ejecutora por contratos, repositorio propio) concede efectos **uno a uno**: `autoridad.efectos`
y `autoridad.prohibidos` sobre el vocabulario `leer, escribir, borrar, ejecutar, red, git-local,
git-remoto, fusionar, publicar, delegar, escribir-cupula`, y la puerta juzga cada llamada contra esa
lista. Leído en el repositorio de Yema (`docs/gobernanza.md`, `nucleo/contrato.py`,
`nucleo/puerta.py`) el 2026-10-23:

- El validador del contrato solo rechaza efectos desconocidos y efectos que estén a la vez en
  `efectos` y `prohibidos`. No hay ninguna regla sobre **combinaciones** (búsqueda de
  `compos|combina|incompatib` en el núcleo: una sola aparición, que trata órdenes de shell compuestas,
  no efectos).
- Combinaciones que hoy un contrato puede conceder sin aviso, cada efecto legítimo por separado:
  (1) `contexto.cupulas` con una cúpula N2+ **y** `git-remoto` o `publicar` sobre un repositorio
  público: lo leído puede acabar publicado; (2) cúpula N2+ **y** `red`; (3) `escribir` sobre rutas
  que otro sistema ejecuta (`.github/workflows/*`, hooks de git) **y** `git-remoto`: código ejecutado
  con secretos de CI; (4) `escribir` sobre rutas que ejecuta una orden permitida (módulos o tests del repo que
  `python3 -m unittest` importa) **y** `ejecutar` esa orden. Sin la condición de ruta, `escribir` +
  `ejecutar` está en casi todos los contratos útiles y la regla rechazaría casi todo.
- La hipótesis H3 de la línea de investigación del metaharness (L39) prueba 10 familias
  de ampliación de autoridad, todas de **un** efecto fuera de contrato; ninguna de composición.

## Valor y evidencia

- Jung et al., «X-AgentRed», arXiv 2610.13886 (9-oct-2026): construye un grafo dirigido en el que los
  efectos de una herramienta satisfacen las precondiciones de otra y encadena peticiones benignas
  hasta resultados dañinos; en cuatro modelos frontera obtiene 1,77 veces la tasa de caminos dañinos
  del método de referencia STAC. Verificado (abstract).
- de la Chica Rodriguez et al., arXiv 2609.27994 (23-sep-2026): «no composicionalidad constitucional»,
  controles locales que no garantizan resultados colectivos aceptables. Verificado; es propuesta
  conceptual con simulaciones ilustrativas, se usa solo como marco.

## Alcance

La implementación vive en el repositorio de Yema y entra por PR en ese repositorio (rama `agent/*`
que fusiona la operadora). Esta spec fija el contrato; no toca código de Savia salvo la tabla común.

| Slice | Entrega |
|---|---|
| S1 | Tabla de combinaciones tóxicas versionada (`gobierno/composiciones.json` en Yema): cada entrada con `id`, `efectos` (y condiciones: nivel de cúpula, visibilidad del repositorio, rutas ejecutables), `motivo` en lenguaje llano. La combinación (1) lleva la condición `repositorio público`: el contrato declara `contexto.repo_visibilidad` y, si falta o no es interpretable, se trata como público (fail-closed); en repositorio privado (1) no se aplica, y (2) y (3) conservan sus propias condiciones. Lote inicial: las cuatro del Problema; la (4) solo con condición de ruta explícita (como la (3)), y si esa condición no se puede fijar con precisión al implementar, la (4) sale del lote inicial. |
| S2 | Validación al aprobar: un contrato que concede una combinación de la tabla se rechaza salvo que declare `composiciones_aceptadas: [{id, motivo}]`; esa declaración entra en la huella sellada y se muestra en `yema resumen`. |
| S3 | Vigilancia en ejecución: la puerta guarda en el estado del contrato qué clases de efecto ya ocurrieron (p. ej. «leyó cúpula N2»); si la siguiente llamada completaría una combinación de la tabla no aceptada, responde «preguntar» con el motivo de la entrada, aunque el efecto individual esté concedido. |
| S4 | Pruebas negativas: una por entrada de la tabla, en estático (S2) y en secuencia (S3). Nueva familia 11 «composición» para H3 de L39, propuesta a Labs, no ejecutada aquí. |

## Fuera de alcance

- Grafo general de dependencias de herramientas ni búsqueda automática de caminos (X-AgentRed): solo
  una tabla explícita y revisable.
- Composición entre contratos distintos o entre agentes (ver SE-462 para transferencias).
- Efectos E4 (fuera de Yema en v0).

## Criterios de aceptación

| AC | Verificación |
|---|---|
| AC1 | `python3 -m unittest pruebas.test_composicion` (Yema): un contrato con cúpula N2 en contexto, repositorio público y `git-remoto` sin aceptación se rechaza al aprobar con el `id` y el motivo de la entrada. Negativos: el mismo contrato con `repo_visibilidad: privado` se aprueba; con `repo_visibilidad` ausente se rechaza (público por defecto). |
| AC2 | El mismo contrato con `composiciones_aceptadas` válida se aprueba, y cambiar el `motivo` después invalida la huella. |
| AC3 | Negativo secuencial: con un contrato que concede `leer` (cúpula N2) y `git-remoto` **aceptados por separado pero no como combinación**, la secuencia leer-cúpula → `git push` recibe «preguntar»; el push solo, sin lectura previa, se permite. |
| AC4 | Cada entrada de `composiciones.json` tiene al menos una prueba estática y una secuencial; un test recorre la tabla y falla si falta alguna (no pasa en vacío: exige ≥ 3 entradas, las combinaciones (1) a (3), y ≥ 4 solo si la (4) entra en el lote inicial según S1). |
| AC5 | Negativo del propio test: una entrada nueva sin pruebas en un fixture hace fallar AC4. |
| AC6 | Los contratos sin ninguna combinación de la tabla se validan igual que hoy (suite actual de Yema en verde). |
| AC7 | Solo si la (4) entra en el lote inicial (S1). Negativo de acotación: un contrato con `escribir` y `ejecutar` sobre rutas **sin** relación (escribe en `salida/`, ejecuta tests que no importan `salida/`) se aprueba sin aceptación; con la ruta escrita dentro de lo que la orden ejecuta, se rechaza. |

## Riesgos

- Tabla incompleta: da confianza sobre lo que no lista. Se declara en `docs/gobernanza.md` como lista
  mínima, no como garantía.
- Más preguntas a la persona en S3. Cada una lleva el motivo (formato de SE-459).
- Estado de efectos ocurridos manipulable si la ejecutora alcanza el estado: vive junto al contrato,
  en la zona que la puerta ya protege.

## Decisiones de la operadora

- **D1**: lote inicial de combinaciones (propuesta: las cuatro del Problema).
- **D2**: en ejecución, ¿«preguntar» o «denegar» al completar una combinación no aceptada? (propuesta: preguntar).
- **D3**: ¿se acepta la familia 11 para H3 de L39 como trabajo de Labs?

## Delta 2026-10-26

Origen: síntesis de una tesis sobre arquitectura neuro-simbólica (diseño en el repo de investigación privado). No cambia el
status de esta spec.

- **Problema**: la verificación de combinaciones de efectos es la parte de más valor del patrón «LLM + verificador
  externo» (Kambhampati et al., ICML 2024), y aquí se resuelve con un validador determinista sin solver. Falta escrito
  **cuándo** dejaría de bastar, para no meter un motor lógico sin necesidad ni dejar de meterlo cuando haga falta.
- **Criterio para escalar a solver** (z3, clingo o Soufflé), que se mide en la implementación y se publica en su PR:
  reabrir solo si (a) las reglas de composición superan ~20 con interacción entre ellas, (b) aparecen excepciones
  derrotables («prohibido salvo que…» anidado), o (c) el corpus preregistrado de combinaciones dañinas da algún
  false-allow que un solver detectaría y el validador no.
- **AC adicional**: la PR de implementación informa el número de reglas, el número de excepciones y el false-allow /
  false-deny sobre el corpus; si se cumple (a), (b) o (c), abre una decisión para la operadora en vez de añadir el motor.
- **Fuera de alcance del delta**: elegir motor. Cada motor es una dependencia nativa que fijar (SE-465), auditar
  (SE-466) y probar en los dos frontends.

## Evidencia de implementación 2026-12-23 (S1 y S2)

Repositorio de Yema, rama `agent/feat-20261223-se461-composiciones`, commit `1a84689`, sin fusionar. `python3 -m
unittest discover -s pruebas`: 414 pruebas en verde (394 antes).

| AC | Estado | Evidencia (`pruebas/test_composicion.py`) |
|---|---|---|
| AC1 | cubierto | `test_cada_caso_se_rechaza_con_id_y_motivo`, `test_repositorio_privado_no_aplica_la_publicacion`, `test_visibilidad_ausente_o_ininteligible_es_publica` |
| AC2 | cubierto | `test_aceptada_se_aprueba_se_sella_y_se_muestra` |
| AC3 | pendiente (S3) | Ver nota |
| AC4 | parcial | Parte estática: `test_cada_entrada_tiene_prueba_estatica` (3 entradas). La secuencial llega con S3 |
| AC5 | parcial | `test_una_entrada_sin_prueba_hace_fallar_la_comprobacion`, solo para la parte estática |
| AC6 | cubierto | Suite previa en verde. Los dos contratos de ejemplo sí caen en `COMP-CUPULA-RED` y ahora la declaran |
| AC7 | no aplica | La combinación (4) sale del lote inicial (S1): lo que importa una orden no se puede fijar con precisión |

- AC adicional: 3 reglas, 1 excepción (repositorio declarado privado). No hay corpus preregistrado, así que no hay
  medida de false-allow / false-deny. No se cumple (a) ni (b); (c) queda sin evaluar.
- Nota sobre AC3: pide un contrato que conceda `leer` (cúpula N2) y `git-remoto` sin aceptar la combinación, y que la
  puerta pregunte al hacer el push. Con S2 ese contrato no se puede aprobar, salvo en repositorio privado, donde la
  entrada (1) no aplica. Falta decidir qué contrato ejercita S3.
- No cubierto por la validación estática: las cúpulas de `cupulas_lectura` de la política que el contrato no nombra,
  y los contratos aprobados antes de existir una entrada.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| Validador y puerta de Yema | hook PreToolUse de Yema | el mismo núcleo Python vía el plugin de Yema, si existe; si no, sin binding |

### Verification protocol

- [ ] Las pruebas de Yema corren sin frontend.
- [ ] Si Yema tiene binding OpenCode, AC3 se repite con la misma entrada en ese binding.

### Portability classification

- [x] **Sin binding de frontend en Savia**: la lógica vive en el núcleo Python del repositorio de Yema y se entrega por PR allí; en este repositorio no cambia código. (No encaja en PURE_BASH ni DUAL_BINDING: se declara aparte.)
