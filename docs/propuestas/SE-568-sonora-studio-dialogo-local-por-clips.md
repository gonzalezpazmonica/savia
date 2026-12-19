---
id: SE-568
title: "SE-568 — Sonora Studio: producción local de un diálogo a dos voces por clips, con el guion existente y regeneración selectiva"
status: PROPOSED
priority: P1
developer_type: agent-team
created: 2026-12-15
author: Savia
phase: B
risk: L2
human_surface: true
related_specs: [SE-537, SE-566, SE-567, SE-310, SE-075]
origin: "Informe de la operadora sobre la conversación natural de Sonora (2026-12-13), contrastado con el preflight de Codex (2026-12-14). La operadora ya produjo con éxito el guion de un resumen estilo NotebookLM; lo que falla es la voz y la edición. SE-310 (Audio Briefs) está SUPERSEDED por SE-537 y no se reactiva: se recupera solo la idea útil. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-568 — Sonora Studio: diálogo local por clips

> **Estado: PROPOSED. No implementada.** No resucita SE-310 ni crea otra aplicación: es un modo de Sonora que reutiliza su núcleo y sus adaptadores. Studio no es un segundo cerebro.

## Problema

En el repositorio no hay hoy un editor de diálogo hablado: SE-310 propuso Audio Briefs y quedó superseded, y la hipótesis L12 de Labs solo conserva el antecedente. Para convertir un guion ya aceptado en un episodio de 20 a 30 minutos faltan: importarlo sin reescribirlo, asignar dos voces, renderizar por clips reanudables, escuchar en contexto, regenerar **solo** el clip malo y exportar en formatos abiertos con su procedencia. Hoy cada cambio obliga a repetir todo y a perder lo ya bueno.

## Objetivo

Que la persona convierta su guion en un diálogo a dos voces en local, edite clip a clip y exporte un episodio con manifiesto, sin que ninguna fuente salga de su equipo.

## Alcance

- Importar el guion tal cual (`as_is`): conserva texto, fuente y desplazamientos; el modo `as_is` no reformula.
- Plan de diálogo tipado (turnos, pistas, perfil de voz de cada interlocutor, elegido por la persona entre los de SE-566).
- Render por clip con caché por segmento y reanudación.
- Línea de tiempo simple, escucha en contexto, regeneración selectiva, montaje y exportación abierta.
- Manifiesto con revisión, perfil, parámetros, fuente, clip y limitaciones; transcripción y citas.
- Puerta de calidad local: truncamiento, repetición, recorte (*clipping*), silencio inesperado y cifra o negación cambiada.

## Fuera de alcance

- Reescribir o resumir el guion con un modelo (el guion lo produce la operadora o su flujo actual).
- Referencias vocales y clonación (opt-in, otra decisión); publicación y distribución del episodio.
- Dirección de diálogo generativa y motores de diálogo multihablante como dependencia: solo, a lo sumo, como alternativa medida más adelante.
- Reactivar SE-310 o ZeroClaw.

## Criterios de aceptación

Casos positivos:

- **AC-1.** La importación conserva texto, fuente y desplazamientos; `as_is` produce exactamente el texto de entrada (test de igualdad).
- **AC-2.** Un render produce artefactos abiertos y un manifiesto con revisión, perfil, parámetros, fuente, clip y limitaciones.
- **AC-3.** Cambiar un clip re-renderiza solo ese clip y no altera los demás ni la fuente (test de hashes de los clips no tocados).
- **AC-4.** Una escucha de episodio de 20 minutos y sus juicios humanos se documentan aparte de los tests simulados.

Casos negativos:

- **AC-5.** Un fallo al regenerar conserva el render anterior y muestra el error; nunca deja el clip vacío.
- **AC-6.** La puerta de calidad que detecta truncamiento, repetición, recorte, silencio inesperado o cifra o negación cambiada marca «revisión requerida»; nunca éxito silencioso.
- **AC-7.** Sin enlaces, CDN, telemetría ni descargas: el render con la red bloqueada funciona o falla de forma explícita.
- **AC-8.** El conjunto de fuentes se filtra por autorización antes de componer: N3+ no se usa como contexto de ningún proveedor cloud ni para generar guion o audio; compartir o publicar es una decisión humana separada.

## Slices

- **S0.** Contrato del plan de diálogo e importación `as_is`.
- **S1.** Render y caché por segmento, reanudable.
- **S2.** Línea de tiempo, edición, regeneración selectiva y montaje.
- **S3.** Puerta de calidad, exportación con manifiesto y evaluación humana.

## Esfuerzo

L, cuatro slices. S0 es documental y de prueba; no toca el producto.

## Dependencias y relación

- SE-566 (perfiles de voz), SE-567 donde se comparta segmentación y cola, SE-537 para el núcleo; formatos abiertos y codificadores presentes o aprobados.
- N3+ solo en entorno local de confianza.

## Riesgos

- **Duplicar el núcleo de Sonora.** Mitigación: Studio consume los adaptadores; sin motor propio.
- **Un episodio que «suena bien» y miente.** Mitigación: la puerta de calidad no sustituye la escucha humana y AC-6.
- **Fuga por fuentes con datos sensibles.** Mitigación: filtro previo por nivel (AC-8).

## Soberanía y autoridad

Todo local; N3+ nunca sale. La IA propone clips y montaje; la persona decide qué se acepta, se exporta o se publica.
