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

## Permisos (AC-S4)

| | Nivel | Tier | Herramientas | `permission.task` |
|---|---|---|---|---|
| Cada sub-juez (antes) | L1 | mid | read, glob, grep | allowlist vacía |
| `coherence-stage-judge` | L1 | mid | read, glob, grep | allowlist vacía |

## Pendiente

- **Ejecución real de `/coherence-court` antes y después** (Q2 de la spec): no hecha. Los jueces solo existen en `.opencode/agents/` y requiere una sesión de OpenCode con su proveedor.
- Dos ficheros bajo `.claude/` (el comando y el árbol de decisión) se entregan como parche aparte; hasta aplicarlo, AC-S0 queda en rojo por las cuatro líneas del comando.

## Límites

Solo texto, sin herramientas ni sistema de ficheros, reglas léxicas, dos modelos de Claude, A y B no medidas simultáneamente. 16 casos de cumplimiento y 8 limpios. El caso `invalid-mode` no se mide.

## Desviaciones

- `duration_s` se eliminó de `raw.jsonl` antes de commitear (medida de la máquina; no interviene en el análisis).
- Tras el prerregistro se añadió `tests/evals/se527-s2/` a la historia excluida por `tests/se527_retired_refs.py` (las variantes congeladas contienen los nombres antiguos). No afecta a la medida.
