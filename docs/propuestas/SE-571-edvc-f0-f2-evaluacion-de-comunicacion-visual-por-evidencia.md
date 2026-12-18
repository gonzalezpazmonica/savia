---
id: SE-571
title: "SE-571 — EDVC F0–F2: evaluación comparativa en Labs de una vista visual navegable frente a Mermaid, sobre la proyección de SAM"
status: PROPOSED
priority: P3
developer_type: agent-single
created: 2026-12-15
author: Savia
phase: A
risk: L2
human_surface: false
human_surface_exempt: "Es un experimento de investigación en Labs con datos sintéticos; no cambia ninguna pantalla ni flujo del producto."
related_specs: [SE-397, SE-433, SE-362]
origin: "Informe de la operadora sobre Archify y la comunicación visual dirigida por evidencias (EDVC, 2026-12-13), contrastado con el preflight parcial de Codex (2026-12-14). La caracterización de Archify es una hipótesis del informe: no se ha ejecutado ni auditado. Solo spec, sin implementar."
timeline:
  - from: "2026-12-15"
    learned: "2026-12-15"
    value: "PROPOSED"
    source: "orquestadora, encargo de la operadora 2026-12-14"
---
# SE-571 — EDVC F0–F2: vista visual navegable frente a Mermaid

> **Estado: PROPOSED. No implementada. No autoriza instalar Archify, ejecutar sus dependencias ni cambiar SAM, políticas editoriales, catálogo o flujos de PR.** Si la comparación no muestra valor incremental, la decisión es seguir solo con Mermaid.

## Problema

Savia ya proyecta arquitectura: `diagram-generate` produce Mermaid y conserva siempre copia local, `diagram-architect` revisa diagramas, y SAM (SE-397, F1–F3) aporta una fuente arquitectónica única con procedencia, reportes deterministas de deriva solo informativos y un impacto acotado. La guía de estilo prefiere Mermaid o ASCII.

Lo que **no** hay es evidencia de si una vista interactiva y progresiva (navegar de lo general a lo particular, con acceso a la evidencia de cada afirmación) reduce el esfuerzo humano de revisión **sin perder fidelidad, acceso a la evidencia ni soberanía**. El informe propone Archify como candidato; no se ha contrastado contra una versión fijada. Los hallazgos del informe sobre una segunda representación semántica, un esquema ontológico o un contrato general de renderizado de artefactos **duplicarían SAM y F3**, y no se adoptan.

## Objetivo

Decidir con un experimento preregistrado, local y con datos sintéticos si una vista navegable aporta algo medible sobre la misma proyección que Mermaid. Resultado posible: ADOPT, ADAPT, HOLD o REJECT.

## Alcance

- **F0, deduplicación y estado real:** inventario con SHA de Savia, Cortex, Yema, Space y Labs; qué hay implementado, validado, propuesto, obsoleto o desconocido de SAM/F3 y de los contratos reutilizables. Registra búsquedas y límites; un resultado vacío no es prueba de ausencia.
- **F1, auditoría documental del candidato:** versión fijada por SHA o digest, licencia (el informe cita MIT; se verifica), dependencias, llamadas de red, telemetría, requisitos de navegador o modelo y cadena de suministro, sin ejecutar nada.
- **F2, solo con autorización explícita del experimento:** fixture sintético local, adaptador efímero, comparación contra Mermaid sobre la **misma proyección** y los mismos casos preregistrados, evidencia y decisión.

## Fuera de alcance

- Instalar o ejecutar el candidato antes de F0 y F1 y de la autorización de F2.
- Un segundo modelo de datos, ontología, JSON-LD, RDF o SHACL como dependencia.
- Gate obligatorio de PR, delta semántico de PR como veredicto, o cualquier efecto sobre grants, seguridad, aprobación o merge.
- Subgrafos de Cortex y presentación en Space (fase condicionada posterior, solo si F2 es favorable y con HEAD y contratos fijados).
- Generalizar a documentos y presentaciones, story, vídeo y narración, y cambiar el estilo editorial por defecto.
- Datos reales N3+.

## Criterios de aceptación

Casos positivos:

- **AC-1.** El informe de F0 da revisión, fecha y fichero:línea por repositorio autorizado y clasifica cada capacidad (`implemented`, `validated`, `proposed`, `deprecated`, `unknown`).
- **AC-2.** La versión evaluada queda fijada; licencia, dependencias, red, telemetría y comandos de instalación se respaldan con evidencia primaria, y lo no verificable bloquea la fase siguiente.
- **AC-3.** La comparación usa la misma proyección sintética y casos preregistrados: cero nodos o aristas obligatorios perdidos y cero relaciones inventadas aceptadas; cada afirmación enlaza a evidencia o consta como desconocida o inferida.
- **AC-4.** La evaluación humana compara precisión, omisiones, falsos positivos, tiempo y dispersión con orden contrabalanceado e informa tamaño de muestra y límites. El umbral de mejora se preregistra tras el baseline y no puede rebajar seguridad, fidelidad ni precisión.
- **AC-5.** La decisión final incluye coste total (instalación, mantenimiento, CPU y RAM, tiempo humano, almacenamiento), resultados negativos y criterio de rollback.

Casos negativos:

- **AC-6.** Casos negativos preregistrados: SHA cambiado, evidencia rota, arista huérfana, conflicto, fuente retirada, entrada con script o enlace externo, red no disponible, renderizador ausente o interrumpido, PR solo editorial. El resultado bloquea o degrada con estado explícito; nunca reutiliza un artefacto anterior como actual.
- **AC-7.** La prueba de aislamiento observa cero egreso y cero credenciales heredadas; cero escrituras fuera de la salida efímera autorizada. Un intento de red inesperado falla el criterio.
- **AC-8.** Sin renderizador, el fallback textual o Mermaid permite inspeccionar todas las afirmaciones y evidencias; una falla crítica de acceso (teclado, legibilidad) implica HOLD.
- **AC-9.** Ninguna métrica visual ni PASS técnico autoriza adopción: la decisión es humana.

## Slices

- **S1.** Inventario y deduplicación (F0).
- **S2.** Auditoría documental de versión, licencia y cadena de suministro (F1).
- **S3.** Protocolo y fixtures sintéticos preregistrados.
- **S4.** Adaptador mínimo en entorno aislado, tras autorización.
- **S5.** Validación negativa, equivalencia y accesibilidad.
- **S6.** Evaluación humana, decisión y rollback.

## Esfuerzo

6 slices pequeños en SaviaLabs; S1 a S3 son documentales y S4 en adelante requieren autorización expresa.

## Dependencias y relación

- SE-397 (F1–F3: SAM y sus reportes de solo lectura), `diagram-generate`, `diagram-generation`, guía de estilo vigente.
- Acceso de lectura autorizado a Cortex, Yema y Space para cerrar F0; hoy su estado respecto a este tema es desconocido.
- Prioridad P3: investigación local de bajo coste, sin prioridad de producto.

## Riesgos

- **Duplicar SAM con otra representación.** Mitigación: el experimento consume la proyección de SAM; ningún campo nuevo sin delta aprobado a SE-397.
- **HTML activo con código o enlaces.** Mitigación: sin red por defecto, sanitización y aislamiento probados con fixtures (AC-6, AC-7).
- **Preferencia estética tomada por evidencia.** Mitigación: preregistro y AC-9.

## Soberanía y autoridad

Local y sin egreso; N3+ nunca sale a nube. La vista es evidencia auxiliar: una afirmación visual no eleva confianza ni autoridad, y producto, PR, permisos y despliegue siguen en manos de la persona.
