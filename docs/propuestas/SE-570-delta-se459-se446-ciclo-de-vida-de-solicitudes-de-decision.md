---
id: SE-570
title: "SE-570 — Delta a SE-459 y SE-446: ciclo de vida y procedencia de las solicitudes de decisión humana, empezando por un inventario"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-15
author: Savia
phase: B
risk: L3
human_surface: true
related_specs: [SE-459, SE-446, SE-433, SE-343, SE-362, SE-498, SE-396, SE-531]
origin: "Informe de la operadora sobre OpenWorker (2026-12-13) y preflight parcial de Codex (2026-12-14), completado con la lectura de las specs vigentes en main. De las diez líneas del informe, solo esta sobrevive al contraste como delta; las demás quedan descartadas o archivadas (ver «Fuera de alcance»). Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-570 — Delta a SE-459 y SE-446: ciclo de vida de las solicitudes de decisión

> **Estado: PROPOSED. No implementada. No crea autoridad ni una bandeja que apruebe.** Una bandeja transporta solicitudes al mecanismo de autorización que ya existe; no concede nada. No modifica SE-459 ni SE-446 (ambas APPROVED).

## Problema

El informe de OpenWorker propone una «Decision Inbox»: una superficie común de decisiones humanas que reduzca interrupciones sin ampliar la autonomía. El contraste con main deja:

1. **Cubierto.** La tarjeta contestable de SE-459 existe para el grant de merge-sprint: propuesta, motivos, TTL y cómo revocar, atada al manifiesto por su digest. SE-446 trata el canal de aprobación inalcanzable para el agente (prueba de autoaprobación). SE-498 cubre la parada global y la revocación entre ejecutores.
2. **También cubierta, y por eso no se propone spec:** la recuperación durable y la reconciliación de efectos ambiguos. SE-396 (IMPLEMENTING) ya reserva antes de ejecutar, deduplica, conserva como ambigua una ejecución interrumpida y no reejecuta de forma automática. SE-493 (Effect Ledger) y SE-513 se retiraron por falta de consumidor y no se reconstruyen.
3. **No cubierto de forma demostrada:** el **ciclo de vida común** de una solicitud de decisión que no sea un grant de merge. Qué pasa cuando la solicitud caduca, se duplica, entra en conflicto con otra, su cliente se desconecta o cambia materialmente la evidencia; y cómo queda atribuida la resolución a la persona y a la revisión concreta. No se ha inspeccionado, para este informe, qué superficies de aprobación existen hoy en Web, móvil, Space y Sonora, ni si repiten lógica.

## Objetivo

Averiguar con un inventario si hay decisiones perdidas, duplicadas o ambiguas por falta de un ciclo de vida común y, solo si lo hay, fijar ese ciclo como delta de SE-459 y SE-446, sin tocar quién autoriza.

## Alcance

- **Inventario (S0):** por cada superficie existente de aprobación (Web, móvil, Space, Sonora, terminal), qué estados reconoce, cómo autentica, registra, caduca y revoca, y qué consumidores tiene.
- **Contrato de ciclo de vida (S1), si el inventario lo justifica:** propuesta y alternativas comprensibles; efecto, reversibilidad y alcance exactos; principal, evidencia y revisión asociadas; vencimiento, revocación, conflicto y cambio material; estado de entrega y de resolución; enrutamiento al autorizador actual.
- **Medición (S2):** baseline de interrupciones por día y tiempo humano por decisión **antes** de fijar ningún objetivo de reducción.

## Fuera de alcance

- Crear una bandeja que apruebe, un grant nuevo, permisos permanentes o un segundo canal de autoridad.
- Recuperación durable y reconciliación de efectos (SE-396); no se reabre SE-493 ni SE-513.
- **Capability SDK** para aplicaciones externas: sin dos consumidores reales identificados; se archiva como idea de Labs.
- **OpenWorker como runtime intercambiable, ACP, aislamiento por plataforma, identidad versionada de agentes, equipos persistentes y telemetría:** son filas o ensayos de la ficha de harness (SE-531) y de la telemetría existente (SE-313, SE-405, SE-534), sin spec propia. Si un ensayo de SE-531 lo pide, se hará allí, con SHA, licencia y red verificados antes de cualquier adaptador.
- Auditar el código de OpenWorker: no se ha hecho y no se presupone ninguna de sus garantías.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El inventario de S0 lista cada superficie de aprobación con SHA, fichero y línea, y separa declarado, implementado, probado y operativo; lo no inspeccionado consta como desconocido.
- **AC-2.** Si se redacta el contrato (S1), la misma semántica de caducidad, revocación y conflicto se observa en todos los clientes que ya existan, con fixtures sintéticos.
- **AC-3.** La resolución de una solicitud queda atribuida a la persona y a la revisión concreta, y se registra sin contenido N3+.
- **AC-4.** El baseline de S2 se publica antes de cualquier objetivo; las garantías no se compensan con mejoras de productividad.

Casos negativos:

- **AC-5.** Silencio, expiración, rechazo, duplicado, conflicto, cliente desconectado, principal no autorizado y cambio material de la evidencia **no aprueban nunca**; el cambio material invalida la decisión anterior.
- **AC-6.** La bandeja no crea grants ni permisos permanentes y no sustituye a SE-459 ni a SE-446.
- **AC-7.** Una solicitud con referencias N3+ solo se muestra en entorno local autorizado y con referencias minimizadas.
- **AC-8.** Si el inventario no encuentra decisiones perdidas ni duplicación, S1 y S2 no se ejecutan y la spec se cierra como NO_GO con ese resultado.

## Slices

- **S0.** Inventario de superficies y estados (documental, solo lectura).
- **S1.** Contrato de ciclo de vida y casos negativos, solo si S0 lo justifica.
- **S2.** Prototipo integrado con baseline medido, solo con S1 aprobado.

## Esfuerzo

M, tres slices; S0 es S y decide si hay S1.

## Dependencias y relación

- SE-459 y SE-446 (S0 de SE-446: prueba de autoaprobación, previa a cualquier cambio de canal), SE-498. Consumidores Web, móvil, Space y Sonora a inspeccionar en S0.
- Regla vigente de «conectar antes de construir»: sin consumidor demostrado no hay construcción.

## Riesgos

- **Una bandeja que se convierta en autoridad por comodidad.** Mitigación: AC-5 y AC-6.
- **Construir sin carencia demostrada.** Mitigación: AC-8, el NO_GO es un resultado válido.
- **Agrupar decisiones y diluir el consentimiento.** Mitigación: solo se agrupa si el alcance exacto es comprensible y está expresamente autorizado, como ya hace el grant por lotes.

## Soberanía y autoridad

Todo local; N3+ no sale. La IA prepara opciones, contexto y evidencia; la persona dispone. Ninguna desconexión, caducidad ni verificación técnica equivale a una aprobación.
