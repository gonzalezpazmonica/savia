---
id: SE-569
title: "SE-569 — Sonora manos libres: captura local opt-in, endpointing conservador y arbitraje de turnos, con pulsar-para-hablar como valor por defecto"
status: PROPOSED
priority: P2
developer_type: agent-team
created: 2026-12-15
author: Savia
phase: C
risk: L3
human_surface: true
related_specs: [SE-537, SE-538, SE-566, SE-567]
origin: "Informe de la operadora sobre la conversación natural de Sonora (2026-12-13), contrastado con el preflight de Codex (2026-12-14). SE-537 excluye expresamente el micrófono abierto y la cancelación de eco. Esta spec va detrás de la aceptación de SE-566 a SE-568 y de una decisión explícita sobre captura continua. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-569 — Sonora manos libres local y arbitraje de turnos

> **Estado: PROPOSED. No implementada. No autoriza encender el micrófono.** Pulsar-para-hablar (SE-537) sigue siendo el valor por defecto hasta que la persona acepte otra cosa tras evidencia.

## Problema

El pulsar-para-hablar cubre el uso vigente. Una conversación con captura continua cambia la superficie de privacidad y exige tres cosas que hoy no existen: detección de fin de turno conservadora, referencia acústica real para no oír a la propia Savia (cancelación de eco) y un árbitro que distinga una interrupción de un «mmm». Los estudios de Labs de 2026-11-26 comparan contratos de reconocimiento pero declaran que no midieron cancelación ni errores; el único análogo en Space es un dictado acotado que la persona revisa, que no demuestra una conversación continua.

## Objetivo

Averiguar con medidas locales si un modo manos libres opt-in es utilizable y seguro, y construirlo solo si lo es, con salida segura a pulsar-para-hablar.

## Alcance

- Detección de actividad de voz, reconocimiento incremental y fin de turno conservador, todo local.
- Cancelación de eco medida con el audio realmente emitido, marcas de tiempo y cambio de dispositivo.
- Estados separados de captura, turno, voz y trabajo; indicador visible permanente; mute y fin siempre disponibles.
- Arbitraje de interrupciones: cada inferencia se invalida cuando llega voz nueva.
- Parciales solo para subtítulos; un único envío por turno confirmado.

## Fuera de alcance

- Cambiar el cerebro de la conversación o los permisos de herramienta (SE-537).
- Voz a voz con un modelo que sustituya a la sesión de Savia: se archiva como investigación de Labs, sin producción.
- Palabra de activación como autoridad y reconocimiento de hablante como identidad.
- Elegir motor de voz (SE-566) o cola de salida (SE-567).

## Criterios de aceptación

Casos positivos:

- **AC-1.** La instalación arranca en pulsar-para-hablar; el manos libres exige una acción explícita por sesión, indicador permanente y un botón de mute/fin probado.
- **AC-2.** Un parcial solo actualiza subtítulos y nunca llama a `send_turn`; solo el transcrito final, revisable o confirmado, produce exactamente un envío.
- **AC-3.** Eco, ruido, pausa larga, «sí, pero…» y backchannel se evalúan en un corpus consentido; se publican N y errores por escenario.
- **AC-4.** La cancelación de eco usa la referencia del audio realmente emitido con sus marcas de tiempo; el resultado se mide en el dispositivo objetivo.

Casos negativos:

- **AC-5.** Sin referencia o dispositivo compatible no se simula la cancelación: se conserva pulsar-para-hablar con aviso.
- **AC-6.** Un error de ejecución o de red, o un detector desconocido, degrada a pulsar-para-hablar o texto con aviso; sin fallback a nube ni voz alternativa.
- **AC-7.** Eventos de generaciones anteriores no se reproducen ni se aplican.
- **AC-8.** Voz, transcripción parcial o palabra de activación **nunca** autorizan herramientas, cancelan trabajo ni confirman acciones.
- **AC-9.** Una prueba de egreso con la red observada cubre captura, reconocimiento, SDK y cachés: cero tráfico saliente.

## Slices

- **S0.** Línea base y prerregistro de pulsar-para-hablar y del experimento de cancelación de eco.
- **S1.** Fin de turno y reconocimiento incremental local, sin envío.
- **S2.** Arbitraje de interrupción y procesado de señal.
- **S3.** Modo opt-in, interfaz, prueba de egreso y evaluación humana.

## Esfuerzo

L, cuatro slices; S0 y S1 son medición y no entregan modo de usuario.

## Dependencias y relación

- Aceptación humana de SE-566 a SE-568; SE-537 estable con pruebas de reproducción; spike de cancelación de eco en el dispositivo objetivo; candidato de reconocimiento con licencia y locale revisados (la evaluación documental de Labs no sustituye la prueba local).

## Riesgos

- **Micrófono abierto como nueva superficie de privacidad.** Mitigación: opt-in por sesión, indicador permanente, AC-9.
- **Cortes y falsos turnos.** Mitigación: endpointing conservador y medición por escenario antes de ofrecerlo.
- **Eco que Savia toma por la persona.** Mitigación: AC-4 y AC-5.

## Soberanía y autoridad

Audio y transcripciones no salen del equipo; N3+ nunca va a un proveedor cloud. La voz es entrada, no autoridad: la persona decide cada permiso en la interfaz o la terminal, y puede cortar la captura en cualquier momento.
