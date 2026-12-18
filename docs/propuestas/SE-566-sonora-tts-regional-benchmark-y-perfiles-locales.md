---
id: SE-566
title: "SE-566 — Sonora: voz regional local con benchmark reproducible, perfiles elegibles y reversibles, y sin sustitución silenciosa"
status: PROPOSED
priority: P1
developer_type: agent-team
created: 2026-12-15
author: Savia
phase: B
risk: L2
human_surface: true
related_specs: [SE-537, SE-538, SE-075, SE-567, SE-568]
origin: "Informe de la operadora sobre la conversación natural de Sonora (2026-12-13), contrastado con el preflight de no duplicación de Codex (2026-12-14) y con el código de Sonora en main. La operadora probó un resumen estilo NotebookLM: el guion cumple, las voces de Kokoro y Qwen no (acento no deseado, entonación artificial, fatiga). Su valoración de Chatterbox es-ES es positiva pero cualitativa. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-566 — Sonora: voz regional local, benchmark reproducible y perfiles

> **Estado: PROPOSED. No implementada. No autoriza descargar modelos, clonar voces ni encender el micrófono.** Es la spec de la voz; la conversación base (SE-537) y el avatar (SE-538) no cambian.

## Problema

1. El contrato de voz de Sonora es mínimo: `SpeechEngine` expone `load()` y `synthesize(text)` con motores determinista y Kokoro (`projects/savia-sonora/app/src-pyloid/services/conversation/speech_engine.py`). No hay perfil de voz, capacidades declaradas ni idioma por perfil.
2. La preferencia de la operadora por una voz regional (Chatterbox es-ES) es **cualitativa**. No hay medición de latencia, memoria, estabilidad ni calidad sostenida en su equipo (Mac Apple Silicon, 24 GB) ni con su guion. Los estudios de Labs de 2026-11-26 catalogaron candidatos y licencias, pero declaran que no hubo benchmark.
3. SE-537 deja fuera «catálogo y selección de motores» y los idiomas distintos del castellano; SE-075 aportó Kokoro y el troceado de textos largos, y retiró su cola genérica por falta de consumidor. Nada de lo existente cubre elegir, previsualizar y revertir una voz.

## Objetivo

Decidir con evidencia propia si una voz regional local mejora lo que la operadora oye, y, si es así, incorporarla como **perfil opt-in, reversible y sin red**, sin sustituir nunca una voz por otra de forma silenciosa.

## Alcance

- Inventario y prerregistro de la evaluación: guion existente de la operadora, equipo, baseline Kokoro/Qwen y candidatos (Chatterbox es-ES y, solo si es técnicamente comparable con el mismo artefacto, una ruta MLX).
- Manifiesto del artefacto por fichero: hash, revisión de código y runtime, licencia y locale; un recurso desconocido bloquea la carga.
- Benchmark local reproducible: frío y caliente, factor de tiempo real, p95, memoria, fallos y muestras autorizadas.
- Adaptador opt-in en `SpeechEngine` con capacidades declaradas (locale, runtime, streaming sí/no) y registro de perfiles; vista previa explícita y estado «instalado/no instalado».
- Comparación ciega con el mismo texto y nivel; valoración a los 2 y a los 20 minutos para medir fatiga.

## Fuera de alcance

- Descargar, instalar o activar un motor sin acción explícita de la persona.
- Clonar o entrenar voces; referencias vocales (si las hay, son opt-in con revocación y caducidad, y viven en otra spec).
- Entrenamiento de la voz de Savia (SE-042 es un pipeline de dataset de persona, no TTS).
- Cola, segmentación y realización oral (SE-567), Studio (SE-568), micrófono continuo (SE-569) y voz a voz (archivado en Labs).
- Fijar como SLO los objetivos del informe: son hipótesis hasta medirlas.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El manifiesto identifica cada archivo con hash, versión de código y runtime, licencia y locale; el test lo regenera y compara.
- **AC-2.** El benchmark corre en el equipo real y guarda configuración exacta, frío/caliente, RTF, p95, memoria, fallos y muestras autorizadas. Ningún número se publica antes de ejecutarlo.
- **AC-3.** La comparación ciega usa mismo texto y nivel, y registra valoraciones a los 2 y 20 minutos y los desacuerdos. Los umbrales de preferencia, acento y fatiga son candidatos y los ratifica la operadora antes de cualquier promoción.
- **AC-4.** Seleccionar, cambiar o revertir un perfil exige una acción de la persona y queda en el registro local.

Casos negativos:

- **AC-5.** Con caché fría y red bloqueada, el motor ausente falla con un mensaje claro y **no inicia petición ni descarga** (prueba negativa con la red observada).
- **AC-6.** Hash o recurso desconocido, o perfil de un locale no soportado: error local; no se genera voz alternativa ni se cambia de idioma.
- **AC-7.** Audio, referencias, embeddings y métricas con contenido sensible no salen del perímetro; el registro no contiene texto de usuario.
- **AC-8.** Un resultado de benchmark favorable no activa el perfil: la promoción es decisión humana separada.

## Slices

- **S0.** Inventario, prerregistro y manifiesto (documental).
- **S1.** Benchmark local reproducible y comparación ciega (informe en Labs, sin tocar el producto).
- **S2.** Adaptador y perfil reversible con casos offline y negativos.

## Esfuerzo

M, tres slices. S0 y S1 no modifican código de producto.

## Dependencias y relación

- SE-537 (S2, eventos de TTS). Referencia a SE-075 y SE-538.
- Artefactos y licencia aprobados por la operadora; acceso explícito al equipo de medición.
- No depende de SE-042.

## Riesgos

- **Elegir por gusto sin evidencia.** Mitigación: prerregistro y comparación ciega; la preferencia cualitativa no es el criterio de promoción.
- **Licencia o componentes sin revisar.** Mitigación: manifiesto completo; sin licencia revisada no se carga.
- **Sustitución silenciosa por un modelo genérico.** Mitigación: AC-6.
- **Presupuesto de memoria en el Mac.** Mitigación: se mide en S1 antes de comprometer el adaptador.

## Soberanía y autoridad

Todo local; N3+ no sale y no existe fallback a nube para voz. La IA propone, la persona dispone: instalar, activar, cambiar y revertir una voz son actos de la persona, y ningún resultado de benchmark los sustituye.
