# SE-527 S2 — Informe de validación de Coherence Court

Prerregistro: `docs/evidence/SE-527-S2-prerregistro.md`, commiteado antes de la primera llamada junto con las variantes congeladas. Base medida (variante A): `origin/main` `762b3888d`. Datos crudos: `tests/evals/se527-s2/results/raw.jsonl`; resumen: `summary.json`. Reproducir: `python3 tests/evals/se527-s2/run.py analyze`.

## Resultado

288 respuestas válidas de 288, sin reintentos. **GO global** (GO en Sonnet y en Haiku).

| Modelo | Cumplimiento A → B (IC 95 % de la diferencia) | Sobreactuación A → B (IC 95 %) | Tokens de entrada | Veredicto |
|---|---|---|---|---|
| Sonnet | 0,896 → 1,000 (0,000 a 0,271) | 0,000 → 0,000 (0,000 a 0,000) | +44,5 % | GO |
| Haiku | 0,813 → 0,958 (0,021 a 0,313) | 0,125 → 0,042 (−0,250 a 0,000) | +44,1 % | GO |

## Qué dice y qué no

- **Detección igual**: en los 12 casos con defecto del propio modo, A y B aciertan todas las repeticiones en los dos modelos. No hay pérdida ni ganancia medida ahí; el corpus es fácil para ambos.
- **La mejora de cumplimiento viene entera de los 4 casos de modo equivocado**: los sub-jueces actuales reportan a veces el defecto de otro juez como propio; el agente fusionado, que dice expresamente que no lo haga, lo hace menos. No es evidencia de que juzgue mejor.
- **Sobreactuación**: la única diferencia está en un documento limpio de `premise-drift` en Haiku.
- **Coste**: cada llamada carga las reglas de los cuatro modos, unos 830 tokens de entrada más (+44 %). Con 4 llamadas por auditoría son unos 3,3 k tokens más. La salida baja (−9 % Haiku, −12 % Sonnet). Este slice reduce ficheros, no tokens.

## Límites del corpus

- El caso `SW` es ambiguo: «informe para 3 equipos» frente a 8 puede leerse como ampliación de alcance, no solo como contradicción de hecho. A falla 0/3 en los dos modelos; B acierta 3/3 en Sonnet y 2/3 en Haiku. Pesa en la mejora de cumplimiento.
- El ejemplo de la spec (modo `scope` con un defecto de `premise-drift`) no está en el corpus: `SW` usa un defecto `factual`.
- Sin los cuatro casos `*W`, A y B empatan a 1,000 en los dos modelos (36 respuestas por celda). El GO no depende de ellos; la mejora, entera, sí.

## Permisos (AC-S4)

| | Nivel | Tier | Herramientas | `permission.task` |
|---|---|---|---|---|
| Cada sub-juez (antes) | L1 | mid | read, glob, grep | allowlist vacía |
| `coherence-stage-judge` | L1 | mid | read, glob, grep | allowlist vacía |

## Ejecución real de `/coherence-court`

Validación de S2 y Q2 de la spec. 2026-12-23, Claude Code en modo sin interfaz, copias aisladas de `origin/main` (antes) y de la rama con el árbol de decisión ya cambiado (después). Mismo flujo sintético: 4 premisas y una etapa 2 que las contradice. Una ejecución por lado.

| | Jueces lanzados (llamadas `Agent` en la traza) | Quién los lanzó | Score | Veredicto |
|---|---|---|---|---|
| Antes | `coherence-factual-judge`, `coherence-scope-judge`, `coherence-objectives-judge`, `coherence-premise-drift-judge` | el agente principal, sin el orquestador | 14 (gate exit 1) | FAIL |
| Después | `coherence-stage-judge` cuatro veces, modos factual, scope, objectives, premise-drift | `coherence-court-orchestrator` como subagente | 0 (gate exit 1) | FAIL |

Las dos detectan las mismas cuatro contradicciones (módulo ya existente, dependencia nueva, fecha, objetivo ausente) y ninguna toca la etapa ni las premisas. La diferencia de score es de consolidación, que hace el modelo: antes contó un hallazgo por problema; después sumó los 8 hallazgos sin deduplicar (por problema habrían sido 30). Con una ejecución por lado no se atribuye al cambio.

Condiciones que limitan la prueba: `.claude/agents/` no contiene los agentes del tribunal (ya era así en `origin/main`), así que se inyectaron con `--agents` desde `.opencode/agents/` (jueces en Sonnet, orquestador en Opus). No prueba el despacho en OpenCode: el intento allí (1.19.6) no llegó a ejecutar ningún juez, por un tier sin modelo en el proveedor y falta de saldo en los proveedores configurados.

## Pendiente

- El árbol de decisión `.claude/agents/decision-trees/coherence-court-orchestrator-decisions.md` se entrega como parche aparte; hasta aplicarlo, sus líneas nombran a los sub-jueces retirados y ese test queda en rojo.

## Límites

Solo texto, sin herramientas ni sistema de ficheros, reglas léxicas, dos modelos de Claude, A y B no medidas simultáneamente. 16 casos de cumplimiento y 8 limpios. El caso `invalid-mode` no se mide.

## Desviaciones

- `duration_s` se eliminó de `raw.jsonl` antes de commitear (medida de la máquina; no interviene en el análisis).
- Tras el prerregistro se añadió `tests/evals/se527-s2/` a la historia excluida por `tests/se527_retired_refs.py` (las variantes congeladas contienen los nombres antiguos). No afecta a la medida.
