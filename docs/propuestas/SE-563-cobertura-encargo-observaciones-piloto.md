---
id: SE-563
title: "SE-563 — Cobertura entre el encargo y sus observaciones: piloto local de conciliación con denominador previo al lanzamiento (SAT, piloto A)"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-14
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-557, SE-498, SE-397, SE-494, SE-534, SE-355]
origin: "Informe de investigación SAT (Sovereign Agentic Telemetry) de la operadora, 2026-12-12, contrastado por el preflight de reutilización y soberanía de Codex el mismo día. Dictamen del preflight: SAT no justifica una plataforma nueva; sí un piloto de cobertura reutilizando lo existente. Adoptada por la operadora el 2026-12-14 («analiza, adopta y añade specs a roadmap»). Solo spec, sin implementar."
timeline:
  - from: "2026-12-14"
    learned: "2026-12-14"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-563 — Cobertura entre el encargo y sus observaciones

> **Estado: PROPOSED. No implementada.** Piloto falsable: ¿una conciliación local entre lo que se encargó y lo que se observó detecta trabajos sin señales que la combinación actual no detecta? Si la combinación actual ya lo resuelve todo, el resultado es NO_GO a pieza nueva y se cierra.

## Problema

Savia ya registra, estima y reconcilia mucho: registro previo al lanzamiento en Pulse, estados derivados, costes con procedencia (SE-557), reconciliación de efectos (SE-498), trazas operativas (SAM F4) y recibos de auditoría. El informe SAT propone una plataforma de telemetría soberana; el preflight lo refuta como plataforma y deja dos huecos concretos, **derivados de lectura de código, no medidos**:

1. **Orden de registro desigual.** El camino `pulse run` persiste el inicio antes de lanzar. El camino de cola de la planta lanza y registra en Pulse después. La garantía «registrado antes de ejecutar» no se hereda en esa ruta. No está probado que una caída haya perdido trabajos reales.
2. **Denominador incompleto.** Los consumidores examinados construyen su cohorte recorriendo lo que llegó (trazas, eventos, recibos). Un encargo con **cero observaciones** no entra en ese recorrido: es invisible justo donde más importa. Hoy no hay una conciliación que parta de lo encargado.

Lo que **no** es un hueco y no se construye: otro dashboard, otro servicio supervisor, otra cola, otro ledger de autoridad, otro almacén de memoria, otro formato de recibo. SE-534 (telemetría con inteligencia) sigue aplazada sin consumidor y no se reactiva; SE-493 retirada no se recupera con otro nombre.

## Objetivo

Medir, con fixtures sintéticos y sin tocar trabajos reales, si una tabla mínima de correspondencias encargo↔intento↔observaciones, más una conciliación de solo lectura, aporta detección que el baseline actual no da. La salida es un informe local y un veredicto GO / SIMPLIFY / NO_GO, no una plataforma.

## Alcance

### D1. Comparadores prerregistrados

- **B0 (baseline honesto):** cola actual + Pulse + logs existentes, con el orden de registro tal cual es. No se debilita artificialmente (nada de «solo hooks»).
- **B1 (candidato):** lo mismo más la tabla de correspondencias y la conciliación.
- **B2 (corrección menor):** B0 con el registro previo al lanzamiento corregido en la ruta de cola. Separa la mejora del orden de la mejora de la conciliación. Si B2 basta, se escoge la solución menor y B1 no se construye.

### D2. Unidad y denominador

- Unidad: **encargo lógico e intento** del manifiesto sintético, fijado **antes** del lanzamiento. Los hijos conocidos entran en su propio denominador.
- El universo interno de un hijo opaco es **desconocido**: se informa límite inferior y nunca 100 %.
- Cobertura = obligaciones satisfechas / obligaciones conocidas, con `pending`, `partial` y `unknown` separados. Nunca se usa como denominador el número de trazas que llegaron.

### D3. Corpus y oráculo

- Diez escenarios, cinco repeticiones por brazo, IDs y orden fijados: normal; rechazo antes de lanzar; caída antes del inicio en Pulse; pérdida de hook; inicio sin terminal; terminal perdido con recibo presente; duplicado y reordenado; reintento tardío; hijo opaco; corrupción o ausencia del almacén. Incluye el límite exacto de caducidad y ambos lados.
- Reloj controlado, fallo inyectado, todo sin red y sin modelo. Las repeticiones de una fixture determinista no cuentan como observaciones independientes de fiabilidad en producción: se dice en el informe.
- **Oráculo independiente:** el manifiesto y el registro del inyector, nunca el mismo ledger que evalúa B1. Un terminal de proceso no prueba aceptación del artefacto: se exigen las evidencias del contrato o se declara la laguna.

### D4. Medidas

Encargos conocidos sin observación; falsos cierres; conflictos preservados; latencia de detección; bytes por intento y P95 de coste temporal. Un fallo de medición se registra como tal, sin excluirlo ni recalcular denominadores.

### D5. Soberanía del piloto

Fixtures sintéticos N1. Nunca se copian cuerpos operativos al repo. Sin exportación OTLP (se mantiene apagada). Sin red. El observador no invoca control, recuperación ni grants. Un dato sin clasificación o identidad se trata como `unknown`, no como PASS.

## Fuera de alcance

- Plataforma, daemon, kernel, proxy de inferencia o colector obligatorios.
- Negociación de niveles de captura por adaptador, correlación duradera entre ejecutores y fan-in con enlaces: **unknown** en el preflight; quedan para decisión posterior con los resultados de este piloto.
- Manifiesto de contexto por inferencia y procedencia de contexto entre harnesses.
- Encolar o relanzar trabajos reales; sustituir Pulse; tocar SE-498.
- Cambiar modelos, límites, grants o facturación con estos resultados.
- Reactivar SE-534 o recuperar SE-493.

## Criterios de aceptación

Casos positivos:

- **AC-1.** Existe un prerregistro sellado (revisión de código, fixtures, oráculo, claves, rúbrica y límite de sobrecoste) con fecha anterior a la primera ejecución de B1.
- **AC-2.** B0, B1 y B2 se ejecutan sobre los mismos 10 escenarios y las mismas repeticiones; el informe publica el denominador conocido por brazo.
- **AC-3.** B1 detecta como `pending` o `unknown` el escenario de encargo con cero observaciones, y B0 queda registrado como lo trata hoy.
- **AC-4.** El informe separa la mejora atribuible al orden de registro (B2) de la atribuible a la conciliación (B1 − B2).
- **AC-5.** Existe un recibo del piloto con commit, protocolo, resultados negativos y desviaciones, al estilo de los recibos EC-* de Cortex, con su propia autorización (no hereda grants).

Casos negativos:

- **AC-6.** Un mutante «unknown → success» y un mutante «sin conciliación» hacen fallar la suite del oráculo.
- **AC-7.** Cero falsos cierres y cero desapariciones silenciosas del denominador en el conjunto adversarial (alterar, eliminar, duplicar, desordenar eventos; disco lleno; caída de proceso).
- **AC-8.** Con B0 resolviendo todos los fallos prerregistrados, el veredicto es **NO_GO a pieza nueva** y el informe lo dice sin matizarlo.
- **AC-9.** Con evidencia insuficiente o sin límite de sobrecoste congelado antes de ver B1, el veredicto es **inconcluyente**, nunca GO.
- **AC-10.** Ninguna fixture contiene datos reales; una búsqueda de rutas personales y de identificadores operativos sobre los artefactos del piloto devuelve cero coincidencias.
- **AC-11.** Los tests de Pulse, de `csc-cadenas` y del plano de control existentes siguen en verde sin modificarse.

## Slices

- **S1.** Prerregistro y sellado: corpus, oráculo, rúbrica, límite de sobrecoste exploratorio congelado. Sin código nuevo.
- **S2.** Fixtures sintéticos, inyector de fallos y oráculo independiente; ejecución de B0.
- **S3.** B2 (corrección de orden) y B1 (tabla + conciliación de solo lectura); ejecución y informe con veredicto.
- **S4.** Decisión de la operadora sobre el veredicto. Si GO: spec separada para integrar; si SIMPLIFY: aplicar B2 solo; si NO_GO: cerrar.

## Esfuerzo

M. Sin servicios nuevos; la mayor parte es diseño de fixtures y oráculo.

## Dependencias y relación

- Reutiliza Pulse (registro previo y estados), el lector de SE-557, SAM F4 y los recibos de auditoría; no los sustituye.
- **SE-564** (contabilidad multifuente) queda condicionada al resultado de esta: solo procede si aquí se logran correspondencias de identidad fiables.
- No toca SE-498 ni SE-557 P2.
- Toca la frontera de ejecución de la planta (núcleo operativo): la implementación de S3 va a revisión humana explícita (SE-362).

## Riesgos

- **Fixture que prueba lo que ya sabemos.** Mitigación: oráculo independiente del ledger evaluado y mutantes obligatorios (AC-6).
- **Baseline débil que hace parecer bueno a B1.** Mitigación: B0 es el mecanismo real actual y B2 aísla la corrección menor.
- **Confundir cobertura con prueba de que el trabajo se hizo.** Mitigación: terminal de proceso ≠ aceptación; resultado, cobertura y autorización se conservan separados.
- **Observación como autoridad.** Mitigación: el observador es de solo lectura y no emite grants ni reanuda efectos.
- **Fuga por nombres, hashes o errores.** Mitigación: solo fixtures N1; export apagado; nada reclasifica automáticamente un dato N3.
- **Retención.** La retención de trazas implica que un inventario histórico completo exige otro tratamiento autorizado; este piloto no conserva más por defecto.

## Soberanía y autoridad

Todo local, sin red ni proveedor. N3+ nunca sale (línea roja vigente); el piloto no exporta nada. La operadora aprueba la spec, el prerregistro y el veredicto; ningún agente promueve el resultado a integración.
