---
id: SE-558
title: "SE-558 — Higiene de las skills de seguridad: claves repetidas, identidad de hallazgo, corroboración independiente y cobertura"
status: PROPOSED
priority: P2
developer_type: agent-single
created: 2026-12-07
author: Savia
phase: A
risk: L2
human_surface: false
related_specs: [SE-519]
origin: "Propuesta externa de la operadora, 2026-12-07, analizada el mismo día; cada punto se ha comprobado en HEAD (3fb8476e2) antes de escribirlo. Decisión de la operadora por pregunta interactiva el 2026-12-07. Solo spec, sin implementar."
timeline:
  - from: "2026-12-07"
    learned: "2026-12-07"
    value: "PROPOSED"
    source: "orquestadora, decisión de la operadora 2026-12-07"
---
# SE-558 — Higiene de las skills de seguridad

> **Estado: PROPOSED. No implementada.** Cuatro correcciones pequeñas, cada una verificada en HEAD. No añade skills, patrones ni procesos nuevos.

## Problema (verificado en HEAD)

1. **Clave `layer` duplicada en el frontmatter de skills.** En `.claude/skills/grc-evidence-analysis/SKILL.md` las líneas 2 y 3 son `layer: peripheral`. La comprobación en HEAD amplía el hallazgo: el mismo defecto está también en `grc-framework-router` y `grc-gap-assessment` (líneas 2 y 3, mismo valor). Ningún validador lo detecta: `scripts/skill-catalog-audit.sh` lee el campo con una expresión regular que toma una aparición y no avisa de repeticiones. Con valores iguales no cambia nada hoy; con valores distintos, cada lector del frontmatter se quedaría con una u otra (la última en un analizador YAML habitual, la primera en uno de expresión regular) sin aviso.
2. **La deduplicación de hallazgos es por CWE, no por identidad de defecto.** `.claude/skills/nuclei-scanning/SKILL.md` (sección «Deduplicacion con hallazgos LLM», líneas 67-75) manda comparar el CWE de cada hallazgo del escáner con el del agente atacante y fusionar los que coinciden. Dos defectos distintos con el mismo CWE (otra ruta, otro componente, otra causa) se fusionan y uno desaparece del informe.
3. **La coincidencia escáner + LLM cuenta como corroboración.** La misma sección (paso 3) marca «confirmado por ambas fuentes (mayor confianza)». Si el hallazgo del LLM se ha construido leyendo la salida del escáner, o ambos comparten la misma señal, no hay dos observaciones independientes y la confianza se infla.
4. **«Herramienta ausente» no tiene estado en la salida.** El mismo fichero emite un aviso de texto cuando el escáner no está instalado («SKIP… escaneo complementario omitido», líneas 27-34) y una tabla de degradación (líneas 95-101) que dice «skip con aviso, pipeline continúa». Pero el resultado del escaneo no lleva un estado de cobertura: el informe final de «sin hallazgos» se parece a «no se evaluó», y el agotamiento de tiempo o una salida parcial no tienen tratamiento.

## Alcance S0

- **(a) Claves repetidas.** Quitar la línea duplicada en las tres skills y añadir al auditor del catálogo de skills el rechazo de cualquier clave repetida en el frontmatter (no solo `layer`).
- **(b) Identidad del hallazgo.** Agrupar por **huella del hallazgo** (CWE, ubicación y componente afectado, con la regla de normalización escrita en la skill) y no por CWE solamente. Dos hallazgos con el mismo CWE y huella distinta no se fusionan.
- **(c) Corroboración independiente.** Marcar «corroborado» solo si las dos fuentes no derivan una de la otra (el agente no ha leído la salida del escáner para producir el hallazgo, o lo declara y la coincidencia no suma). El texto de confianza lo dice expresamente.
- **(d) Cobertura.** El resultado del escaneo declara un estado por componente: `evaluado`, `no evaluado` (herramienta ausente), `bloqueado` (permisos o alcance), `inconcluso` (tiempo agotado o salida parcial). «Sin hallazgos» solo es válido bajo `evaluado`.

Todo el cambio es de texto de skill y de un auditor existente. Sin código de producto nuevo.

## Consumidor

Las skills y agentes que ya las usan: `pentester`, `security-attacker`, `security-auditor`, `/security-audit` y el auditor del catálogo de skills de la CI. Encaja en el resto de calidad de S27 (y, por su tema, se coordina con SE-519, que define la severidad determinista de los hallazgos).

## Criterios de aceptación

Casos positivos:

- **AC-1.** Las tres skills tienen una sola clave `layer`; el auditor del catálogo falla con una skill de prueba con clave repetida (valor contradictorio e igual) y pasa con las tres corregidas.
- **AC-2.** Un par de hallazgos con el mismo CWE y huella distinta se informan los dos.
- **AC-3.** Un par con la misma huella de fuentes distintas se informa como uno, con las dos fuentes anotadas.
- **AC-4.** Un escáner ausente, un tiempo agotado y una salida parcial dan resultados distinguibles de «0 hallazgos» (estados `no evaluado`, `inconcluso`, `evaluado`).

Casos negativos:

- **AC-5.** Una skill con clave repetida de valor contradictorio es rechazada por el auditor; no se toma «la última» sin aviso.
- **AC-6.** Un hallazgo del LLM derivado de la salida del escáner no se marca como corroborado; el texto de confianza lo dice y el caso tiene fixture.
- **AC-7.** Con la herramienta ausente, el informe nunca dice «sin hallazgos»: dice «no evaluado».
- **AC-8.** Ningún invariante existente del auditor del catálogo de skills cambia de comportamiento (la suite actual sigue en verde).
- **AC-9.** El cambio no debilita ningún gate ni cambia la severidad de ningún hallazgo (la severidad sigue siendo asunto de SE-519).

## Esfuerzo

S.

## Riesgos

- **Falsos fusionados o falsos duplicados.** Una huella demasiado fina duplica hallazgos; demasiado gruesa los fusiona. Mitigación: regla de normalización escrita en la skill, fixtures con casos de las dos clases y la huella conservada en el informe para poder revisar.
- **Auditor más estricto rompe skills ajenas.** Mitigación: se comprueba en HEAD el conjunto de skills antes del cambio (hoy, tres) y se corrigen en la misma PR.
- **Alcance creciente.** El estado de hallazgo (confirmado, refutado, duplicado) y la severidad determinista son SE-519; esta spec no los define.

## Fuera de alcance

- Estados de ciclo de vida del hallazgo y separación de severidad, confianza y prioridad (SE-519).
- Nuevas skills, bibliotecas de patrones o ablación de documentación de skills.
- Cambios en el cálculo de la puntuación de seguridad.

## Dependencias y relación

- Coordina con SE-519 (PROPOSED) para no duplicar vocabulario; no depende de ella.
- No toca a una persona: no necesita escenas ni prototipo (SE-505).
