---
id: SE-572
title: "SE-572 — Delta a SE-506: afirmaciones cuantitativas verificables con recibo, solo para informes de Labs y condicionado a reactivar SE-506"
status: PROPOSED
priority: P3
developer_type: agent-single
created: 2026-12-15
author: Savia
phase: A
risk: L1
human_surface: false
human_surface_exempt: "Genera comprobaciones y ficheros de informe; no cambia ninguna pantalla ni flujo de conversación."
depends_on: [SE-506]
related_specs: [SE-506, SE-449, SE-262, SE-497]
origin: "Informe de la operadora sobre GEO y la fábrica de capacidades agénticas (2026-12-12), contrastado con el preflight de Codex (2026-12-14). De sus capacidades, solo la verificación de cifras («Notary») sobrevive al contraste como delta; el resto está cubierto o diferido (ver «Fuera de alcance»). Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-572 — Delta a SE-506: afirmaciones cuantitativas verificables

> **Estado: PROPOSED. No implementada. Condicionada:** SE-506 está DEFERRED y este delta no la reactiva; solo se ejecuta si la operadora reactiva SE-506. No crea un «Notary» ni un fichero canónico nuevo.

## Problema

SE-506 propone fichas de estudio y afirmaciones con atribución determinista: cita literal, localizador y revisión, sin que un modelo juzgue la atribución (un panel de tres jueces locales aprobó por mayoría 21 de 150 falsedades plausibles). Eso verifica **citas**. No cubre la **cifra medida**: un valor con unidad, estadístico, denominador, ventana y vínculo con las entradas y la ejecución que lo produjo. Hoy una cifra en un informe de Labs no se puede recomputar desde su recibo, y una cifra tomada de una fuente externa o un objetivo pueden leerse como medición propia.

## Objetivo

Añadir a SE-506 un tipo de afirmación cuantitativa, alineado con los estados epistémicos de SE-449 y con los recibos que ya existen (SE-262 y los de cada ejecución), con verificación determinista, en un piloto opt-in sobre informes de Labs.

## Alcance

- Campos de la afirmación cuantitativa: valor, unidad, estadístico, denominador, ventana y manifiesto de entradas, mapeados a SE-449 (`measured`, `external_reported`, `target`, `unknown`).
- Verificación determinista de las operaciones permitidas: recomputar el estadístico desde un recibo ligado a ejecución, commit, configuración y entradas exactas.
- Piloto opt-in en informes y benchmarks de Labs; fixtures sintéticos positivos y negativos.

## Fuera de alcance

- Un gate global, un comando de shell lanzado desde un recibo, o un fichero canónico nuevo.
- Reactivar SE-506 o SE-449 (decisión de la operadora, separada).
- El resto del informe GEO: no se abre spec de arquitectura semántica común, catálogo federado de ontologías, motor de alineamiento, perfil RDF/OWL/SHACL, motor de verdad incremental, planificador de consultas ni fábrica de capacidades. Están cubiertos por SE-496, SE-401, SE-489, SE-497, SE-481 y SC-007 de Cortex, o diferidos sin consumidor; no se añaden dependencias ni motores.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Un recibo ligado a ejecución, commit, configuración y entradas exactas permite recomputar el estadístico y obtener el mismo valor.
- **AC-2.** Un valor sin medida se conserva como `unknown` o `target`, nunca como cero.
- **AC-3.** Un valor copiado de una fuente externa conserva el estado `external_reported`.

Casos negativos:

- **AC-4.** Cambiar unidad, entrada, hash o salida, o usar un artefacto obsoleto, rechaza la verificación.
- **AC-5.** Una medición parcial, o con permiso revocado, no devuelve VERIFIED.
- **AC-6.** Ningún claim produce efectos de autoridad ni ejecuta comandos.
- **AC-7.** Fixtures sintéticos cubren conversión de unidades, cero observado frente a no medido, redondeo, y la distinción de identificadores, años y versiones, que no son cifras métricas (el informe mide los falsos positivos y el coste humano).

## Slices

- **S1.** Contrato (campos y mapeo a SE-449) más verificador y fixtures; un solo slice si el chequeo de hueco lo confirma.

## Esfuerzo

S, un slice, subordinado a la reactivación de SE-506.

## Dependencias y relación

- Reactivación de SE-506 por decisión de la operadora; vocabulario de SE-449; recibos SE-262 y los de la ejecución. Sin reactivación, esta spec queda aparcada.
- Pendiente fuera de esta spec: el delta de impacto incremental y barrera de obsolescencia sobre SE-497 y SC-007 queda sin spec hasta que se abran sus slices y gates; se retoma entonces.

## Riesgos

- **Un verificador que da por buena una cifra mal etiquetada.** Mitigación: AC-2, AC-3 y AC-4.
- **Falsos positivos al clasificar números.** Mitigación: AC-7 y medición en el piloto.
- **Crecer hacia un gate global.** Mitigación: fuera de alcance explícito; un gate exigiría su propia spec.

## Soberanía y autoridad

Local y determinista, sin modelos en la verificación. Un recibo, un hash o una verificación técnica no conceden acceso ni autoridad: la persona decide qué cifra se publica.
