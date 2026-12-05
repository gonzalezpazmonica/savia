---
id: SE-086
title: SE-086 — Ubiquitous-language extractor (DDD glossary from conversations + memory-graph)
status: IMPLEMENTED
origin: mattpocock/skills/ubiquitous-language + domain-model (MIT) — análisis 2026-04-27
author: Savia
priority: media
effort: M 5h
related: SPEC-027 memory-graph, SE-076 episodic memory, SE-082 architectural-vocabulary
approved_at: "2026-04-27"
applied_at: "2026-06-24"
expires: "2026-06-27"
era: 190
---

# SE-086 — Ubiquitous-language extractor

## Why

Cada proyecto tiene términos de dominio propios (en SaviaFlow: "spec", "slice", "Era", "AC"; en Voicebox: "chunk", "crossfade"; en pm-workspace: "agent", "skill", "hook"). Hoy esos términos se mencionan en specs, code review, memoria, sin un glosario centralizado. Cuando un agente o un humano nuevo entra en un proyecto, descubre el vocabulario por osmosis o lo inventa, generando drift.

Pocock implementa el patrón DDD "ubiquitous language" en dos skills:
- `ubiquitous-language/SKILL.md` — extractor que toma una conversación y produce un glosario
- `domain-model/SKILL.md` — gestiona `CONTEXT.md` (glosario) + `docs/adr/` (decisiones)

pm-workspace ya tiene infra parcial: `memory-graph.py` (SPEC-027) extrae entidades de la JSONL store, y SE-076 Slice 1 añadió episodes con `entities: [...]`. Falta un puente: extraer entidades de dominio (no técnicas — no "memory-graph.py", sí "Era", "slice", "spec") y consolidarlas en un `CONTEXT.md` del proyecto.

Coste de no adoptar: el vocabulario de cada proyecto deriva, agentes nuevos pierden tiempo aprendiéndolo, specs lo reinventan. Coste de adoptar: ~150 LOC de python (extractor) + ~80 LOC de markdown (skill).

## Scope (M 5h, 2 slices)

### Slice 1 (S 2h) — Skill `.opencode/skills/ubiquitous-language/`

`SKILL.md` (~80 LOC) con instrucciones para que el agente:

1. Lea la conversación reciente (últimos N turnos) o el path indicado
2. Extraiga términos de dominio (no técnicos): nombres con mayúscula, conceptos repetidos, jerga del proyecto
3. Para cada término, infiere definición desde el contexto
4. Pregunta a la usuaria si hay términos faltantes o malinterpretados
5. Escribe en `projects/<proyecto>/CONTEXT.md` (proyectos con CLAUDE.md propio) o pregunta dónde

Trigger: usuaria dice "extrae glosario", "ubiquitous language", "/glossary", o agente identifica >5 términos repetidos sin glosario presente.

Atribución MIT a `mattpocock/skills/ubiquitous-language/SKILL.md` + `domain-model/SKILL.md` en header.

### Slice 2 (M 3h) — Bridge a memory-graph

`scripts/extract-domain-entities.py` (~150 LOC):

- Toma JSONL store (`output/.memory-store.jsonl`) o un path arbitrario
- Filtra entries por `topic_key` o `project` field
- Extrae candidatos de domain term (regex + heuristics — case-sensitive multi-word, not in stop-list, not technical infrastructure terms)
- Cross-references contra `CONTEXT.md` existente: marca *new* (candidato a añadir), *existing* (ya documentado), *inconsistent* (CONTEXT.md tiene definición distinta del uso reciente)
- Output: `output/domain-entity-report-<project>-<date>.md` con tabla `term | mentions | inferred-definition | status`
- Modo `--auto-update CONTEXT.md` para añadir términos *new* automáticamente con definición tentativa marcada `[REVIEW]`

Cross-reference desde SE-076 episodic memory: episodes con `entities` field que coinciden con CONTEXT.md términos se marcan en grafo con edge `DOMAIN_TERM` (ya tenemos `MENTIONED_IN`).

## Acceptance criteria

### Slice 1
- [ ] AC-01 `.opencode/skills/ubiquitous-language/SKILL.md` ≤80 LOC compliant SE-084
- [ ] AC-02 Atribución MIT a Pocock
- [ ] AC-03 Skill describe trigger + proceso 5-pasos
- [ ] AC-04 Tests BATS ≥6 estáticos

### Slice 2
- [ ] AC-05 `scripts/extract-domain-entities.py` ejecutable, modos report + auto-update
- [ ] AC-06 Output incluye 3 status (new/existing/inconsistent)
- [ ] AC-07 `--auto-update` marca términos nuevos con `[REVIEW]` (no claim definitiveness)
- [ ] AC-08 Tests BATS ≥10 (extracts terms, marks status correctly, refuses overwrite without --auto-update flag)
- [ ] AC-09 SE-076 grafo emite edge `DOMAIN_TERM` cuando entities coinciden con CONTEXT.md
- [ ] AC-10 CHANGELOG fragment

## No hace

- NO crea CONTEXT.md automáticamente en cada proyecto — usuario decide dónde existe
- NO sustituye ADRs (`docs/adr/`) — ese es scope futuro (SE-### post Era 190 si vale la pena)
- NO genera definiciones autoritativas de términos — siempre marca `[REVIEW]` en auto-update
- NO toca `memory-graph.py` core — Slice 2 añade solamente el edge type `DOMAIN_TERM`

## Riesgos

| Riesgo | Prob | Impacto | Mitigación |
|---|---|---|---|
| Falsos positivos en extracción (términos que parecen dominio pero son código) | Alta | Bajo | Stop-list explícita; usuaria revisa output siempre antes de auto-update |
| CONTEXT.md drift vs uso real | Media | Medio | `inconsistent` status detecta drift; auditor periódico (no Era 190) |
| Solapa con architectural-vocabulary.md (SE-082) | Baja | Bajo | Distinto: SE-082 = vocabulario arquitectónico universal; SE-086 = términos de dominio per-proyecto |

## Dependencias

- OK SPEC-027 memory-graph.py existe
- OK SE-076 Slice 1 episodic memory (entities field) IMPLEMENTED batch 72
- OK `.opencode/skills/` directory
- Sin bloqueantes externos. Independiente de SE-081-085, SE-087.

## OpenCode Implementation Plan

### Bindings touched

| Componente | Claude Code | OpenCode v1.14 |
|---|---|---|
| Skill | `.opencode/skills/ubiquitous-language/SKILL.md` | autoload via AGENTS.md regen |
| Extractor | `scripts/extract-domain-entities.py` | python puro, idéntico |
| Memory-graph edge | `scripts/memory-graph.py` (Slice 2) | mismo |

### Verification protocol

- [ ] Smoke: extractor produce report sobre store de prueba con términos sembrados
- [ ] Skill invocable desde OpenCode v1.14 idéntico a Claude Code
- [ ] Edge `DOMAIN_TERM` aparece en grafo tras Slice 2

### Portability classification

- [x] **PURE_PYTHON + DOCS**: python + markdown, cross-frontend trivial.

## Referencias

- `mattpocock/skills/ubiquitous-language/SKILL.md` + `domain-model/SKILL.md` — fuente
- Eric Evans "Domain-Driven Design" — origen del término "ubiquitous language"
- SPEC-027 `scripts/memory-graph.py` — infra Phase 1
- SE-076 episodic memory — entities field

## Enmienda propuesta 2026-11-28: estado `certified (persona, fecha)` y el extractor nunca certifica

> **Estado de la enmienda: PROPOSED.** No cambia el estado de esta spec (IMPLEMENTED); vale cuando la operadora la apruebe y fusione la PR que la trae.
> Origen: análisis de NVIDIA/auto-ontology del 2026-11-28 (commit `086b25ec1d`, Apache-2.0): cada término generado lo certifica una persona. Se adopta la idea, no el software. Verificado en main 232c55af6.

### Decisión de la operadora (2026-11-28, pregunta interactiva)

> «Esquema de Vaults falla cerrado, Estado certified, Gate de no cubierto»

Esta enmienda cubre «Estado certified». El esquema de Vaults va en la enmienda R7 de SE-481 y el gate de no cubierto en SE-541.

### Por qué no va junto al gate de no cubierto

Se valoró unirlos (pieza 6 del encargo) y no comparten consumidor: el estado `certified` lo consumen la skill `ubiquitous-language` y los `projects/<p>/CONTEXT.md`, que no están en ninguna cúpula; el gate de SE-541 lo consume la respuesta que sale de `vault_rag`. Juntarlos ataría un cambio de formato de unas horas a una spec con superficie humana y prototipo previo.

### Reconciliación con la implementación A1 (rama glosario-certificado)

La implementación A1 sustituye a C1, C3 y C4 en estos puntos: una certificada cuya definición explícita cambia pasa a `[INCONSISTENT] {state: certified, person, date}` (conserva persona y fecha; no vuelve a `draft` ni usa columna `Anterior`); `stable` y el `existing` que escribía el export antiguo se leen como `stable`, no como `draft`; y el export conserva el estado previo de cada fila y no escribe `existing`. Si se aprueba la enmienda, se alinea con A1.

### Problema (verificado en main 232c55af6)

1. **`stable` no dice quién lo validó ni cuándo.** Estados en `.claude/skills/ubiquitous-language/SKILL.md:78` y `docs/rules/domain/ubiquitous-language.md:39`: `stable`, `[REVIEW]`, `[INCONSISTENT]`. Un término revisado por la persona y uno que alguien escribió como `stable` a mano son indistinguibles.
2. **El extractor pierde el estado al reescribir.** `scripts/extract-domain-entities.py:98-119` (`load_context_md`) solo lee término y definición, y descarta la columna de estado. `--export-glossary` (`export_glossary`, líneas 229-248) **reescribe el fichero entero**: a un término ya existente le pone como estado la palabra literal `existing` (línea 244), con lo que borra `stable`.
3. **`--export-glossary` borra términos.** Las filas salen solo de los candidatos de la extracción con al menos dos menciones (`build_report`, líneas 146-167). Un término del `CONTEXT.md` que no se vuelve a mencionar desaparece al exportar. Contradice la restricción de la skill «Never delete existing terms from CONTEXT.md» (`SKILL.md:94`).
4. `--auto-update` (`auto_update_context`, líneas 198-226) sí respeta lo que hay: solo añade términos nuevos con `[REVIEW]`.

### Qué se propone

- **C1 — Estados.** `draft` (lo propone el extractor o un agente; sustituye a `[REVIEW]`, que se sigue leyendo como `draft`), `certified (persona, AAAA-MM-DD)` e `[INCONSISTENT]`. `stable` se lee como `draft` con la nota «sin certificar (estado anterior)»: no se convierte en certificado sin que nadie lo haya revisado.
- **C2 — Quién certifica.** Solo la persona, en el paso 4 de la skill (validar con la persona), por pregunta interactiva término a término o en bloque explícito. La persona es la del perfil activo; sin perfil no se certifica. La skill escribe la respuesta literal en el informe de la sesión.
- **C3 — El extractor nunca certifica.** Ningún camino de `extract-domain-entities.py` escribe `certified`. Si lee un término ya `certified`, lo conserva tal cual (texto y estado). Si la definición cambia, el término vuelve a `draft`, con la anterior en una columna `Anterior` hasta que la persona lo certifique de nuevo.
- **C4 — Exportar no destruye.** `--export-glossary` conserva todos los términos y estados que ya existían, aunque no se mencionen en esta extracción, y nunca escribe `existing` como estado.

### Criterios de aceptación

| AC | Criterio |
|---|---|
| AC-C1 | **Negativo:** ninguna combinación de opciones del extractor (`--auto-update`, `--export-glossary`, ambas) escribe `certified` en `CONTEXT.md` (test sobre el fichero resultante) |
| AC-C2 | **Negativo:** un `CONTEXT.md` con un término `certified (Ana, 2026-11-20)` sale de `--export-glossary` con el mismo estado y la misma definición (hoy sale `existing`) |
| AC-C3 | **Negativo:** un término del `CONTEXT.md` que no aparece en la extracción sigue en el fichero tras `--export-glossary` (hoy desaparece) |
| AC-C4 | Un término `certified` cuya definición cambia vuelve a `draft` con la definición anterior visible |
| AC-C5 | `stable` y `[REVIEW]` antiguos se leen como `draft`; nada se convierte en `certified` sin el paso de la persona |
| AC-C6 | **Negativo:** la skill sin perfil activo no certifica y lo dice |
| AC-C7 | Las dos suites actuales (`tests/test-ubiquitous-language.bats`, `tests/test-se-086-ubiquitous-language.bats`) siguen verdes o se actualizan con motivo en la PR |

### Slice

Uno solo, tier 2: extractor (C3, C4) con tests que fallan antes, `SKILL.md` y `ubiquitous-language.md` (C1, C2). Estimación de unas 3 horas.

### Riesgos

- **Proyectos con `CONTEXT.md` lleno de `stable`** pierden la apariencia de validado. Es intencionado: lo que nadie certificó no se presenta como certificado.
- **La certificación en bloque** puede volverse un clic sin leer. *Mitigación:* la skill enseña cada término y su definición antes de la pregunta; la respuesta literal queda en el informe.
