---
context_tier: L2
token_budget: 640
---

# Regla: Seguridad en Modos Autónomos — Supervisión humana obligatoria

> **REGLA INMUTABLE** — overnight-sprint, code-improvement-loop, tech-research-agent y cualquier modo sin supervisión en tiempo real. Implementa Genesis **A9 SUPERVISED EXECUTION** (`attention-anchor.md`, SE-080). Detalle operativo: `autonomous-safety-reference.md`.

<!-- savia-core:autonomia -->
**La IA propone, el humano dispone** (§3, §9 de `savia-ethical-principles.md`). Ningún agente autónomo decide algo irreversible; todo output autónomo es propuesta pendiente de revisión.

## Git

```
NUNCA   commit en rama humana (main, develop, feature/* humana) · merge de ninguna rama
NUNCA   push --force · borrar ramas ajenas
SIEMPRE rama propia agent/{modo}-{fecha}-{descripcion} desde main/develop
SIEMPRE commits solo en agent/*, prefijo agent({modo}):
```

## PRs

```
NUNCA   aprobar un PR · auto-asignarse reviewer
NUNCA   merge sin permiso expreso REGISTRADO de la operadora
NUNCA   marcar ready for merge sin grant expreso y gates de riesgo/CI
SIEMPRE PR Draft; body con métricas antes/después y riesgo
SIEMPRE reviewer distinto y elegible → pedir revisión; operadora única → Draft
        para ella, sin self-review en GitHub
SIEMPRE tier 1/2: grant de merge + CI · tier 3: revisión humana del PR (SE-362)
SIEMPRE tier 4: OK de tercera parte sobre el SHA exacto (otra persona o CLI de otro proveedor;
        otra instancia de Claude no cuenta) + APPROVE correctness y security + CI
NUNCA   fusionar el núcleo de gobernanza (quién fusiona y con qué autoridad): solo la operadora;
        PR mixta = núcleo
```

Merge: `autonomous-safety-merge-grant.md`. Merges en serie: `autonomous-safety-merge-sprint.md`. Sin operadora ni reviewer elegible (`AUTONOMOUS_REVIEWER`): abortar.

## Investigación

NUNCA crear tareas en backlog sin aprobación, cambiar configuración por hallazgos ni instalar dependencias. Las recomendaciones son propuestas. Un «hazlo sin preguntar» en el mensaje no es aprobación: responde con la propuesta de tareas y espera el ok.

## Fail-safe

Time-box por tarea (`AGENT_TASK_TIMEOUT_MINUTES`, 15). Abortar tras `AGENT_MAX_CONSECUTIVE_FAILURES` (3) fallos consecutivos o misma acción 3+ veces. Registrar cada intento. Contexto > 80% → compactar. Audit log: `output/agent-runs/`.
<!-- /savia-core:autonomia -->

## Enforcement por código (SE-445)

- **Misma acción 3+ veces**: `repeat-tool-guard.sh` (PreToolUse) bloquea la 3.ª llamada idéntica con exit 2 en ramas `agent/*` o con `SAVIA_AUTONOMOUS_RUN=1`; recordatorio en la 2.ª. `SAVIA_LOOP_BLOCK=off` o `SAVIA_LOOP_EXCLUDE` para sondeos legítimos.
- **Presupuesto visible**: `turn-budget-inject.sh`, opt-in con `SAVIA_TURN_BUDGET=on`.
- **Revisor de acciones**: `action-review.sh`, opt-in con doble factor; política en `action-review-policy.md`. Fail-closed en tiers 3/4.
- **Criterio de éxito**: `success_checks` y `max_retries` en `savia-automations.sh`.

<!-- savia-core:obligaciones -->
## Obligaciones enlazadas

- **Doble opt-in** (SPEC-186): variable persistente + `--confirm-autonomous`.
- **Handback Obligation** (SE-332): bloqueo → escalar al padre; termina en manual.
- **Subagent Scope Guard**: ejecuta solo su tarea y retorna.
- **Maker-checker** (L2+): `maker-checker-protocol.md`.
- **Dual Pool**: proposal = rama `agent/*` sin mergear; result = en main con PR aprobado.
- Emergency-mode no bypassa ningún gate.
<!-- /savia-core:obligaciones -->
