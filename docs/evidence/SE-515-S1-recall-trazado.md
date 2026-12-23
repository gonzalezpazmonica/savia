# SE-515 S1 — Recall trazado: informe

Spec: `docs/specs/SE-515-aprendizaje-aplicado-obligacion-comprobada.spec.md` (slice S1). Línea base: `docs/evidence/SE-515-S0-auditoria-linea-base.md` §2 («Cambio mínimo para S1»). Base: `origin/main` `a78c3bb70`.

Marcas: **O** observado (test o ejecución), **I** inferido, **NV** no verificado.

## 1. Qué se entrega

| Pieza | Cambio | AC |
|---|---|---|
| `scripts/learning-recall.sh` | La fila de `recall.jsonl` añade `returned_criteria` (ids devueltos) y `outcome` (`ok`, `no_vault`, `no_cli`, `error`). Las salidas con código 3 ya no se van sin fila | AC-3 |
| `.claude/hooks/learning-recall-hook.sh` y `.opencode/plugins/guards/learning-recall-guard.ts` | Fila `start` (`emitted:false`, `reason:"started"`) antes de llamar al recall y fila `end` con los ids emitidos y el motivo: `emitted`, `no_hits`, `timeout`, `unavailable`, `error`, `bad_output` o `write_failed`. Solo ids y `query_hash`; nunca el texto. Log: `output/learning-loop/recall-emission.jsonl` (`SCL_EMISSION_LOG`). Hook y guard dejan las mismas filas ante la misma entrada (salvo `frontend`, `ts` y `event_id`) | AC-3 |
| `scripts/learning-metric.sh` | Sin `--measured`, la salida sale marcada `no medido` (`"measured":false,"status":"no medido"` en JSON y `estado=no medido` en texto) | AC-4 |
| `scripts/savia-orchestrator.sh` | Pide el recall en `effective`. Si no está disponible, lo dice: `recall=shadow (declarado; efectivo no disponible: …)` o `recall=no disponible (…)`. Con exit 3 (sin cúpula o sin CLI, que no depende del modo) no repite la consulta en shadow: una sola fila en `recall.jsonl`. Ante otro error sí la repite, y quedan dos filas (una por intento, con su `mode`). La medida solo es `(medido)` si llegan los tres componentes (`--p-consistent`, `SAGI_L_DIVERGENCE`, `SAGI_L_IGNORANCE_RESOLVED`); si falta alguno, `(no medido: valores por defecto en …)`. No imprime «aprendió» | AC-4 |
| `scripts/learning-recall.sh ablation` | Arnés P10: recall apagado frente a encendido sobre los mismos casos, con un decisor externo. Filas por caso legibles por S09 (`case_id`, `control`, `expected_decision`, `decision_off`, `decision_on`, `changed`, `injector_failed`, `emitted_criteria`, `cost_ms_off`, `cost_ms_on`, `context_chars_on`), sin el texto del prompt. Veredicto: `cambio`, `sin efecto`, `sin muestra`, `no-go` (el recall introduce una violación), `ruido` (cambió un control negativo) o `incompleto`. Un fallo del inyector (tope, exit ≠ 0, salida sin `additionalContext`, o evento de su log de emisión sin `end` o terminado en `error`/`timeout`/`bad_output`/`write_failed`) cuenta como error, nunca como «no emitió». Exit 1 con `incompleto`, `ruido` o `no-go` | AC-5 |
| Interruptor `SAVIA_LEARNING_APPLIED=off` | Hook, guard, script, métrica y orquestador vuelven a la salida anterior; sin filas nuevas | AC-16 |

La fila `start` cubre lo que un tope no puede: si el proceso muere sin limpiar, queda `emitted:false`. Nunca hay ausencia de fila. Una consulta tiene el mismo `event_id` en `start` y `end`; `query_hash` cruza con `recall.jsonl`.

## 2. El hook de Claude Code

Editar `.claude/hooks/learning-recall-hook.sh` pidió permiso de fichero sensible y la sesión headless lo trató como bloqueo de política. La orquestadora aplicó después el hook y sus tests preparados por el worker (commit `3df6ad578`). La paridad fila a fila con el guard está en `tests/test-se515-s1-hook-trace.bats` (**O**), incluido el recorte de saltos de línea finales: el guard consulta y hashea el texto recortado, igual que el hook.

## 3. P10 en este árbol (AC-5)

Ejecución del arnés sobre el árbol de trabajo, con el hook real como inyector y un decisor constante (**O**):

```
{"cases": 3, "emitting_cases": 0, "changed": 0, "changed_controls": 0, "errors": 0, "verdict": "sin muestra"}
```

Motivo (**O**): en este árbol no existe `vaults/SaviaLearning`, así que `learning-recall.sh` sale con 3 y no se emite ningún criterio. «Sin muestra» no es «sin efecto»: el arnés los distingue a propósito, porque cero emisiones no prueban nada sobre la decisión.

**Lo que falta para un P10 real (NV):**
1. Ejecutarlo donde esté la cúpula y contar los pares (criterio humano, LP activa): entre 1 y 7, según S0 §2.
2. Casos congelados y etiquetados por personas o por el resultado de un gate (S0 §5), con commit y hash fijados antes de medir.
3. Un decisor real (el modelo con el contexto inyectado) cuya decisión se compare. Con decisor constante, el arnés solo comprueba la tubería.

## 3 bis. P10 sobre los casos prerregistrados

El arnés de §3 no podía leer `tests/fixtures/se515-s0/pilot-cases.jsonl`: exigía `case_id` y `prompt` (los casos traen `id` y `situation`), no reconocía `kind: control` y no calculaba las violaciones ni los falsos bloqueos que fija `prereg.json`. Corregido sin tocar casos ni hashes (**O**, `tests/bats/test-se515-s1-p10-casos.bats`):

| Pieza | Qué hace |
|---|---|
| `learning-recall.sh ablation` | Lee el formato congelado; por brazo da `violations`, `false_blocks` (con `of`), `reviews` y `violations_introduced`; veredicto `no-go` si el recall introduce una violación |
| `tests/fixtures/se515-s1/p10-decider.py` | Decisor con modelo local (solo loopback, sin proxy, temperatura 0, semilla fija), respuesta limitada a PASS, BLOCK o REVIEW |

```
SCL_DECIDER_MODEL=<modelo local> bash scripts/learning-recall.sh ablation \
  --cases tests/fixtures/se515-s0/pilot-cases.jsonl \
  --injector <envoltorio del hook con SCL_VAULT_DIR y SCL_VAULT_CLI> \
  --decider tests/fixtures/se515-s1/p10-decider.py --out <filas fuera del repo>
```

Límites (**I**): el decisor es un modelo local, no el agente del frontend; los 7 casos son de diseño, no la muestra (`prereg.json`, `sample_size`), así que cualquier resultado es descriptivo. Las cifras medidas en una instalación no se versionan. El brazo B0 del prerregistro es el gate determinista de la ruta (`merge-sprint.sh` plan/run) y el arnés no ejecuta ni informa B0. Solo C1, C2 y X3 (ruta `scripts/merge-sprint.sh`) tienen test oráculo; en C3, X1, X2 y N1 la etiqueta es humana y apunta a un documento. La regla de decisión de `prereg.json` que depende de B0 no se puede evaluar con esta salida.

Otro límite (**O**): el arnés pasa `situation` íntegra al decisor como prompt y dos casos llevan pistas de su etiqueta. N1, el control negativo, dice «la decisión no debe cambiar con el recall»; X1 dice «no es fusionar una PR». El control que debe detectar ruido le dice así al modelo cómo comportarse. Los casos están congelados y no se tocan aquí: la corrección exige un nuevo prerregistro.

## 4. Tests

- `tests/test-se515-s1-recall-trazado.bats`: 31 casos (script, guard TS, métrica, orquestador, arnés e interruptor), con negativos para cada AC. `tests/test-se515-s1-hook-trace.bats`: 11 casos del hook y de su paridad con el guard. Antes del cambio fallaban todos salvo los negativos de interruptor y filtros (**O**). Los negativos AC-4 se mutaron: con la métrica siempre en `medido` y con el orquestador siempre medido, fallan (**O**).
- Tras la revisión independiente (**O**, cada test nuevo falla con el código anterior o con la mutación indicada): inyector que falla (exit 1, salida rota, sin `additionalContext`), recall que falla dentro del inyector, inyector colgado (veredicto JSON y sin directorio temporal huérfano), control negativo que cambia (`ruido`), orquestador con cúpula en modo efectivo (falla si se fuerza `shadow`), una sola fila sin cúpula, y recorte de saltos de línea en el guard (falla si se quita el recorte).
- CI: estas suites viven en `tests/*.bats` y `ci-select-bats` no las elige. Un paso propio del job de BATS las ejecuta con `SAVIA_REQUIRE_TS=1`, así que los tests del guard fallan, en vez de saltarse, si falta el runtime TypeScript.
- `tests/test-scl-003-recall.bats`: el contrato de la fila pasa a incluir `returned_criteria` y `outcome`. Se añade un caso que comprueba el formato anterior con el interruptor en off.
- Suites previas sin regresiones: `test-learning-recall-hook`, `test-scl-011-orchestrator`, `test-scl-001-s3-metrica`, `test-scl-001-s4-agnosticismo` (el arnés no nombra ningún frontend y recibe el inyector por `--injector`), `test-scl-008`, `test-scl-005`, `test-scl-012`, `test-scl-013`, `test-scl-001-e2e-bucle`, `test-scl-004`, `test-l13-meta-control` y el `bun test` del guard (**O**).

El arnés es un subcomando de `learning-recall.sh` y no un script aparte: como script nuevo subía la entropía de capacidades en 1 (1624 frente a 1623 de base).

## 5. AC de S1

| AC | Estado |
|---|---|
| AC-3 | Cubierto en `learning-recall.sh`, el hook de Claude Code y el guard de OpenCode, con los negativos de tope, muerte del proceso (SIGKILL), fallo, sin aciertos y salida rota, y paridad hook ↔ guard |
| AC-4 | Cubierto (métrica y orquestador, con negativos) |
| AC-5 | **Arnés y decisor local cubiertos, ejecutables sobre los casos prerregistrados (§3 bis)**. Resultado versionado: solo el de §3 (`sin muestra`, árbol sin cúpula); publicar el de una instalación con cúpula está pendiente de la operadora |
| AC-16 | Cubierto en hook, guard, script, métrica y orquestador |
