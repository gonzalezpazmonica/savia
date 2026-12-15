---
id: SE-564
title: "SE-564 — Contabilidad de consumo por intento entre fuentes sin doble conteo: proyección sobre fixtures, condicionada a SE-563 (SAT, piloto B)"
status: PROPOSED
priority: P3
developer_type: agent-single
created: 2026-12-14
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-563, SE-557, SE-355]
origin: "Informe de investigación SAT de la operadora (2026-12-12) y preflight de Codex: la normalización de coste por intento entre fuentes tiene sentido solo si SE-563 logra correspondencias de identidad fiables. Adoptada por la operadora el 2026-12-14 como pieza condicionada. Solo spec, sin implementar."
timeline:
  - from: "2026-12-14"
    learned: "2026-12-14"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-564 — Contabilidad de consumo por intento entre fuentes

> **Estado: PROPOSED. No implementada. Condicionada a SE-563.** No se inicia hasta que SE-563 cierre con correspondencias de identidad fiables. Sin ellas, el resultado es «no conciliable».

## Problema

El consumo de un intento puede llegar por varias fuentes: el flujo `stream-json` que lee SE-557, el ledger de `savia-runs` y el uso que reporta el motor de Space. Cada algoritmo deduplica **dentro de su fuente** (acumulados por sesión y correcciones identificadas en SE-557; llamadas sumadas en `savia-runs cost`, que parte de cero y no tiene clave de evento). El transporte duplicado del mismo intento **entre** fuentes no está resuelto por ninguno. Sumarlas sin contrastar identidad y granularidad puede contar dos veces, o convertir un desconocido en cero.

Lo que **no** es novedad y no se rehace: la procedencia por cifra, «desconocido ≠ cero», las correcciones y el mínimo conocido (SE-557); el coste sigue siendo estimado por el cliente, no facturado.

## Objetivo

Probar sobre fixtures sintéticos que una proyección común por intento, que reutiliza el lector de SE-557, no suma doble ni convierte desconocidos en cero, y que es equivalente a SE-557 en las entradas legacy admitidas. No es un servicio económico.

## Alcance

### D1. Fixtures y oráculo

- 24 fixtures selladas antes de ejecutar, con un oráculo de **eventos únicos por intento** independiente del código bajo prueba.
- Cobertura mínima: duplicados dentro y entre ficheros; acumulados y reinicios; caché; reintento fallido; padre inclusivo e hijo; corrección; contradicción entre fuentes; dato ausente; cero medido; identidad ambigua; suscripción sin factura.
- Se conservan los importes originales y su fuente. Nunca se completa un desconocido con una estimación de tokens sin etiquetarla.

### D2. Comparador

Resultados actuales de cada fuente por separado frente a la proyección correlacionada. La equivalencia con SE-557 se comprueba sobre las entradas legacy que ese lector admite.

### D3. Identidad

Solo se correlaciona por identificadores fiables. Si faltan, el resultado es **no conciliable**: no se casa por nombre ni por proximidad temporal.

## Fuera de alcance

- Sustituir P2 de SE-557, su experimento de modelos o la decisión de enrutado pendiente.
- Cambiar modelos, límites, grants o facturación con estos resultados.
- Validar con proveedores reales o facturas: queda para un trabajo posterior autorizado.
- Cualquier servicio, almacén o dashboard nuevo.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Las 24 fixtures y el oráculo están sellados con fecha anterior a la ejecución.
- **AC-2.** La proyección da exactitud completa frente al oráculo en las 24 fixtures, con conflictos explícitos y no resueltos en silencio.
- **AC-3.** Equivalencia con SE-557 en las entradas legacy admitidas.

Casos negativos:

- **AC-4.** Cero sumas dobles y cero desconocidos convertidos en cero.
- **AC-5.** Un mutante que suma padre+hijo y otro que convierte `null` en `0` son detectados por la suite.
- **AC-6.** Con identidades ambiguas el resultado es `no conciliable`; ninguna fixture se resuelve por nombre o por tiempo.
- **AC-7.** Los tests de SE-557 y de `savia-runs` existentes siguen en verde sin modificarse.
- **AC-8.** Ninguna fixture contiene datos reales.

## Slices

- **S0 (puerta).** Verificar que SE-563 cerró con correspondencias de identidad fiables. Si no, esta spec se cierra como «no conciliable».
- **S1.** Sellado de fixtures y oráculo.
- **S2.** Proyección de solo lectura sobre el lector de SE-557 y ejecución.
- **S3.** Informe y decisión de la operadora.

## Esfuerzo

S–M, tras la puerta de S0.

## Dependencias y relación

Depende de SE-563 (identidad). Reutiliza SE-557 sin modificar su contrato. No toca grants ni facturación.

## Riesgos

- **Falsa precisión.** Una suma «exacta» de estimaciones sigue siendo una estimación; el informe conserva la procedencia por cifra.
- **Fixtures que reproducen el algoritmo.** Mitigación: oráculo de eventos únicos independiente y mutantes.
- **Uso indebido del resultado.** No se usa para decidir modelos o límites sin su propia spec.

## Soberanía y autoridad

Local, sin red, fixtures N1. La operadora aprueba la spec y decide tras el informe; ningún cambio de enrutado o de límites se deriva de este piloto.
