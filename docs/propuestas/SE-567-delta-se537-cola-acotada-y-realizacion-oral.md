---
id: SE-567
title: "SE-567 — Delta a SE-537: cola de voz acotada, síntesis y reproducción solapadas, y realización oral fiel al texto"
status: PROPOSED
priority: P1
developer_type: agent-single
created: 2026-12-15
author: Savia
phase: B
risk: L2
human_surface: true
related_specs: [SE-537, SE-538, SE-075, SE-566]
origin: "Informe de la operadora sobre la conversación natural de Sonora (2026-12-13), contrastado con el preflight de Codex (2026-12-14) y con el código de `tts_worker.py` y `sentences.py` en main. Delta a SE-537, no spec nueva de conversación. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-567 — Delta a SE-537: cola acotada y realización oral

> **Estado: PROPOSED. No implementada. No modifica SE-537** (APPROVED); precisa tres puntos que su texto deja abiertos. SE-537 conserva su estado y sus slices.

## Problema

SE-537 ya prescribe cola, época y corte de voz separado de la cancelación del trabajo. El código lo cumple en lo básico (`tts_worker.py`: época y `deque`; `sentences.py`: `SentenceStream` sobre el troceador común). Quedan tres huecos comprobables:

1. **Síntesis y reproducción en serie.** El worker sintetiza una frase completa antes de reproducirla: mientras suena la frase N no se calcula la N+1, así que cualquier frase lenta abre un silencio técnico. No hay límite de cola en segundos de audio ni en texto pendiente.
2. **Trazas sin sentido físico.** Los eventos de nivel y reproducción existen, pero no se distingue el primer PCM generado, la entrega al dispositivo y el audio realmente audible; no se correlaciona instancia y época en todos los eventos.
3. **Segmentación y texto hablado.** Sin troceador disponible, el *fallback* corta por caracteres (puede partir una palabra o un grafema). No hay normalización oral (cifras, siglas) con trazabilidad al texto canónico ni control de que cifras, fechas y negaciones sobrevivan.

## Objetivo

Reducir los silencios sin cambiar la semántica de SE-537, y hacer que lo que se oye sea fiel a lo que se muestra.

## Alcance

- Productor/consumidor con límites de cola por tiempo de audio y por texto; la síntesis de N+1 ocurre mientras suena N.
- Descarte por época e instancia de texto o audio que llegue tarde, sin alterar la interfaz.
- Eventos de reproducción correlacionados por instancia y época; medición separada de primer PCM, entrega al dispositivo y audio audible.
- Segmentación con límite de espera, cortes por palabra o grafema cuando falta el troceador, y normalización oral anclada al texto canónico (que es el que se muestra siempre).
- Verificación de hechos críticos (cifras, fechas, negaciones, nombres) entre texto canónico y texto hablado.

## Fuera de alcance

- Cambiar el flujo de conversación, el permiso por herramienta o la cancelación de ejecución (SE-537).
- Avatar y boca (SE-538), salvo verificar que el nuevo motor conserva el evento de nivel y la época.
- Elegir motor o voz (SE-566); micrófono continuo (SE-569).
- Fijar los valores de laboratorio del informe como SLO: se fijan tras medir.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Con un motor lento simulado, la síntesis de N+1 empieza durante la reproducción de N y la cola nunca supera su límite (test con motor falso y reloj controlado).
- **AC-2.** Texto o audio viejo que llega tras incrementar la época no se reproduce ni cambia la interfaz.
- **AC-3.** Cifras, fechas, negaciones y nombres del texto canónico están en el texto hablado; el *fallback* de segmentación no divide palabra ni grafema (casos Unicode).
- **AC-4.** La medición en el Mac separa primer PCM, entrega al dispositivo y audio audible, y se guarda junto con la versión.

Casos negativos:

- **AC-5.** Muerte, fallo o reinicio del worker termina con el texto visible y un estado honesto; nunca un éxito silencioso.
- **AC-6.** Cola vacía, saturada, texto muy largo y cancelación concurrente están cubiertos por tests.
- **AC-7.** Callar la voz no cancela la ejecución y cancelar la ejecución no se infiere del indicador de voz (invariante de SE-537, conservado).
- **AC-8.** Una normalización que cambia una cifra, fecha o negación falla el test y se muestra el texto canónico sin normalizar.

## Slices

- **S1.** Cola acotada, solape de síntesis y reproducción, descarte por época (races y límites).
- **S2.** Segmentador, normalización oral y traza medida en el Mac.

## Esfuerzo

M, dos slices, dentro de `projects/savia-sonora`.

## Dependencias y relación

- SE-537 S2 y S3; si el motor cambia (SE-566), el contrato de eventos se verifica contra el nuevo adaptador antes de acoplarlo.
- Aprobación del delta por la operadora; mientras tanto, SE-537 no se reescribe.

## Riesgos

- **Condiciones de carrera al solapar.** Mitigación: AC-2 y AC-6 con reloj controlado.
- **Normalizar de más y falsear lo dicho.** Mitigación: el texto canónico manda y AC-8.
- **Objetivos de latencia presentados como medidos.** Mitigación: se miden en S2 antes de fijarlos.

## Soberanía y autoridad

Sin red ni telemetría nueva; el texto hablado nunca sale del equipo. La voz y el indicador no conceden ni retiran autoridad: los permisos de herramienta siguen en la interfaz o la terminal.
