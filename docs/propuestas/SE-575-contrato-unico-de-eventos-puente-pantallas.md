---
id: SE-575
title: "SE-575 — Contrato único de eventos entre el puente y sus pantallas"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-23
author: Savia
phase: B
risk: L3
human_surface: true
related_specs: [SE-396, SE-459, SE-570]
origin: "Comparación del canal propio con AG-UI (2026-12-23). Decisión de la operadora: copiar ideas sin adoptar el protocolo ni sus dependencias. Solo spec, sin implementar."
timeline:
  - from: "2026-12-23"
    learned: "2026-12-23"
    value: "PROPOSED"
    source: "encargo de la operadora 2026-12-23; aprobación pendiente"
---
# SE-575 — Contrato único de eventos entre el puente y sus pantallas

> **Estado: PROPOSED. No implementada, no aprobada.**

> **Ninguna respuesta de una pantalla es una autorización.** Solo hace que el núcleo
> consulte la suya. El contrato transporta preguntas y respuestas; no concede
> permisos, no amplía autonomía y no sustituye a ningún control existente.

## Qué problema resuelve

Savia se puede usar desde una página web o desde un teléfono. Ninguna de las dos
habla con el asistente directamente: hablan con un programa intermedio, **el
puente** (`scripts/savia-bridge.py`), que les va mandando la respuesta a trozos:
texto, «estoy usando tal herramienta», «he terminado», «ha fallado». Cada trozo es
un **evento**.

Hoy no hay un documento que diga qué eventos existen ni qué campos lleva cada uno.
El puente, la web y el móvil tienen cada uno su propia idea, escrita en su propio
lenguaje. Cuando no coinciden no salta ningún error: la pantalla muestra un dato
vacío o no muestra nada. Dos casos ya ocurridos en la web:

- leía el nombre de la herramienta en un campo que el puente no manda, y mostraba
  «unknown»;
- ante un rechazo del puente no miraba el código de respuesta, y el chat se quedaba
  sin contestar.

Ambos se corrigen aparte. Los tests de cada lado no los vieron porque cada lado se
probaba contra sus propios ejemplos.

Además, «ha terminado» significa hoy varias cosas. Un turno completo, un turno
cortado a medias y un turno que espera a la persona no se distinguen con garantías:
el móvil, por ejemplo, da por terminado un flujo que se cierra sin aviso de fin.

## Lo que se propone

### 1. Un solo esquema

Un fichero JSON Schema, `schemas/bridge-events.schema.json`, es la única definición.
Junto a él, ejemplos en `tests/fixtures/bridge-events/`: secuencias válidas y
secuencias que deben fallar. **Los mismos ficheros** se prueban en los tres lados:

| Lado | Prueba | Qué comprueba |
|---|---|---|
| Puente | pytest | Lo que emite cumple el esquema |
| Web | vitest | Cada ejemplo produce el estado esperado |
| Móvil | tests unitarios de Android | Cada ejemplo produce el `StreamDelta` esperado |

Se conservan los nombres que el puente ya usa (`type`, `text`, `tool`, `tool_id`).
Los campos en curso de la web y el móvil se ajustan al puente, no al revés.

### 2. Versión declarada en el primer mensaje

La pantalla indica en su petición la versión que entiende (`protocol`). El puente
abre la respuesta con `{"type": "start", "protocol": "1.0"}`. A quien no declara
versión se le sigue sirviendo el formato actual. Una versión mayor que la pantalla
no conoce es un error visible; una menor distinta, un aviso.

### 3. Tres finales distintos

Cada turno acaba en exactamente un evento `done` con su `outcome`:

| `outcome` | Significa | La pantalla |
|---|---|---|
| `finished` (acabado) | El asistente completó el turno | Cierra la respuesta |
| `stopped` (parado) | Se cortó: fallo, cancelación, límite de tiempo | Muestra el motivo y que está incompleta |
| `waiting` (esperando) | Hay una pregunta abierta | Muestra la pregunta |

`error` explica el motivo y no sustituye a `done`. Un flujo que se cierra sin `done`
es `stopped`, nunca `finished`.

### 4. Lo desconocido avisa; lo conocido mal formado falla

- Un tipo de evento o un campo que la pantalla no conoce: aviso registrado y
  contado, y el turno sigue.
- Un evento conocido al que le falta un campo obligatorio o lo trae de otro tipo:
  el turno pasa a `stopped` con un error visible. Nunca se rellena con un valor
  inventado como «unknown» o una cadena vacía.
- Una línea que no se puede leer: igual que un evento mal formado.

### 5. No se sigue con una pregunta abierta

- Con una pregunta abierta, un mensaje nuevo en la misma sesión se rechaza con un
  código propio y la referencia de la pregunta.
- **Contestar** y **abandonar** son operaciones distintas. Contestar lleva la
  referencia de la pregunta y la respuesta. Abandonar cierra el turno como
  `stopped` sin respuesta: no cuenta como «sí» ni como «no».
- Agotar el plazo o perder la conexión equivale a abandonar.
- Una pregunta admite una sola resolución; la segunda se rechaza.
- En todos los casos, lo que la acción preguntada llegue a hacer lo decide el
  control de autorización del núcleo, no el mensaje recibido.

## Qué se reutiliza

- El formato de eventos actual del puente y los tipos de cada pantalla
  (`StreamEvent`, `BridgeStreamEvent`, `StreamDelta`).
- La traducción por adaptador de SE-396 (`scripts/bridge_cli_adapters.py`) y su
  regla de que sin evento de fin verificado no hay éxito.
- El directorio `schemas/` y las suites de test que ya tiene cada lado.
- El ciclo de vida de las solicitudes de decisión es de SE-570 y las tarjetas de
  aprobación son de SE-459. Este contrato solo fija cómo viajan por este canal.

## Fuera de alcance

- Adoptar AG-UI, su SDK o cualquier dependencia nueva.
- Reactivar, reparar o retirar el canal de permisos interactivos del puente, hoy
  dormido: lo decide la operadora.
- Crear permisos, grants o un segundo canal de autoridad.
- Cambiar la autenticación o el transporte.

## Slices

| Slice | Contenido | Cambia comportamiento |
|---|---|---|
| S0 | Inventario de eventos reales, esquema y ejemplos; los tres lados los leen en test | No |
| S1 | Puente: `start` con versión y un único `done` con `outcome` | Solo para quien declara versión |
| S2 | Web: tres finales, avisos y fallos | Sí, Web |
| S3 | Móvil: lo mismo | Sí, Móvil |
| S4 | `waiting`, contestar y abandonar | Sí. Requiere antes la decisión de la operadora sobre el canal interactivo |

## Criterios de aceptación

1. Existe un único esquema, y los tres lados ejecutan en CI el 100 % de los ejemplos
   compartidos. Un ejemplo nuevo sin expectativa en algún lado hace fallar su suite.
2. Renombrar en el puente un campo obligatorio hace fallar al menos un test en cada
   uno de los tres lados.
3. Con versión declarada, el primer evento es `start` con `protocol` y el último es
   el único `done`, en el 100 % de los ejemplos, incluidos los de fallo, tiempo
   agotado y proceso ausente.
4. Ningún ejemplo sin `done`, o con `error`, acaba como `finished` en ninguna
   pantalla.
5. Cada ejemplo con un tipo desconocido termina y registra un aviso; cada ejemplo
   mal formado acaba en `stopped` con error visible. Cero valores de relleno.
6. Con una pregunta abierta, el mensaje nuevo se rechaza; contestar, abandonar,
   agotar el plazo y contestar dos veces tienen un ejemplo cada uno con resultado
   distinto y comprobado.
7. Un test demuestra que una respuesta afirmativa de la pantalla, con el control
   del núcleo denegando, no ejecuta la acción.
8. Un cliente que no declara versión recibe el mismo formato que antes de S1.

## Vuelta atrás

Cada slice va en su propio cambio y se revierte solo. S0 no toca producción. Como
el formato actual se sigue sirviendo a quien no declara versión, revertir S2 o S3
(dejar de declararla) devuelve la pantalla al comportamiento anterior sin tocar el
puente. Retirar S1 exige haber revertido antes S2 y S3. No hay datos que migrar.
