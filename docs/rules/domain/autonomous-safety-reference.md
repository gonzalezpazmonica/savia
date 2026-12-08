---
context_tier: L2
token_budget: 1500
---

# Seguridad en modos autónomos — referencia

> Anexo bajo demanda de `autonomous-safety.md` (SPEC-181). Los gates viven en
> el núcleo, que se carga al arrancar; aquí está el detalle operativo. Leer
> cuando se lance, audite o depure un run autónomo.

### Convención de ramas autónomas

| Modo | Patrón de rama | Ejemplo |
|------|----------------|---------|
| Overnight Sprint | `agent/overnight-{YYYYMMDD}-{tarea}` | `agent/overnight-20260312-fix-linter-warnings` |
| Code Improvement | `agent/improve-{tipo}-{id}` | `agent/improve-coverage-auth-service` |
| Tech Research | `agent/research-{tema}` | `agent/research-ef-alternatives` |

## Reglas de investigación — Notificación humana

```
NUNCA  → Crear tareas en el backlog sin aprobación
NUNCA  → Modificar configuración del proyecto basándose en hallazgos
NUNCA  → Instalar dependencias nuevas

SIEMPRE → Generar informe en output/research/{tema}-{YYYYMMDD}.md
SIEMPRE → Notificar a AUTONOMOUS_RESEARCH_NOTIFY al completar
SIEMPRE → Las recomendaciones son PROPUESTAS, no acciones
```

## Configuración requerida

La revisora (`AUTONOMOUS_REVIEWER`) es identidad de autoridad: sale de la
persona, nunca del workspace, que cualquier agente puede escribir.
`scripts/savia-env.sh` (`savia_autonomous_reviewer()`) aplica esta cadena:

```
1) SAVIA_AUTONOMOUS_REVIEWER en el entorno de la persona (la puerta G2 de pre-tribunal-gates.sh la ignora: solo lee el fichero del punto 2)
2) ~/.savia/preferences.yaml  autonomous_reviewer: "@handle"
   solo si fichero y ~/.savia son de la persona, no son enlaces, no los
   escribe el grupo ni otros (700/600) y están fuera del workspace
3) "@local-user"  (sin revisora: no es una identidad)
```

Ese handle es una propuesta, no una autoridad: el agente corre con el mismo UID y
puede escribir el fichero. La autoridad la da GitHub. La puerta G2
(`scripts/lib/g2_github_reviewer.py`) lo acepta solo si
`gh api repos/<owner>/<repo>/collaborators/<handle>/permission` (owner y repo del
remoto `origin`) devuelve `write`, `maintain` o `admin`; si no es una cuenta bot
(`type == Bot` o sufijo `[bot]`); y si no es la identidad del agente. Esa identidad
sale de `SAVIA_AGENT_IDENTITY` (handles separados por comas, siempre rechazados), de
la cuenta con la que `gh` empuja y del login del correo noreply de git
(`<id>+<login>` en el dominio noreply de GitHub); estas dos últimas se toleran solo si el handle
es la operadora única del repositorio (la única persona con escritura). Falla
cerrado, sin caché: sin red, sin `gh`, sin autenticación, 404, otro permiso, handle
vacío o con caracteres fuera de `[A-Za-z0-9-]`.

`AUTONOMOUS_REVIEWER` en `.claude/rules/pm-config.local.md` y el `user.email`
local de git del repo ya no cuentan: se avisa por stderr. Migración en
`docs/migracion-revisora-fuera-workspace.md`. `AUTONOMOUS_RESEARCH_NOTIFY`
(a quién avisar, sin autoridad) sigue en `pm-config.local.md`.
### Gate de arranque

Reviewer distinto elegible: solicitar revisión. Si la operadora autenticada es
la única colaboradora, usar PR Draft y revisión propia con CI y grant expreso;
GitHub rechaza self-review. Sin operadora ni reviewer elegible: abortar.

## Auditoría

Cada sesión autónoma genera `output/agent-runs/{modo}-{fecha}-audit.log`. Campos mínimos:
- Timestamp inicio/fin
- Tareas intentadas (pr-created / discarded / crash / timeout)
- Ramas creadas · PRs creados (URLs) · métricas agregadas
- Razón de parada (completado / max-tasks / max-failures / timeout global / abort manual)
- `handback_to` — a quién se escaló en cada handback (SE-332; vacío si no hubo escalación)

## Auto Mode — Capa complementaria (Claude Code 2026-03-24)

`claude --enable-auto-mode` bloquea acciones destructivas pre-tool-call. NO
reemplaza esta regla; añade defensa en profundidad (Settings → Auto Mode).
Ref: anthropic.com/engineering/claude-code-auto-mode

## Escalamiento de modelo

Si un agente falla consecutivamente en una tarea:
- Intento 1: tier `fast`
- Intento 2: tier `mid`
- Intento 3: tier `heavy`
- Intento 4+: ABORT — registrar como "requiere intervención humana"

OOM, timeout o error de infra: NO escalar — descartar y continuar.

## Emergency-mode (LocalAI fallback) — SPEC-122

`/emergency-mode` cambia SOLO el endpoint (`ANTHROPIC_BASE_URL` → LocalAI), **no bypassa** los gates. Rama `agent/*`, PR Draft y revisión de la operadora o reviewer elegible siguen obligatorios. Ver `emergency-mode/SKILL.md` y `emergency-mode-protocol.md`.

## Subagent Scope Guard — SE-146

Cuando un agente o skill se invoca como **subagente delegado** (recibe una tarea concreta desde un orquestador), debe:

```
1. EJECUTAR solo la tarea asignada — sin activar workflows de orquestación completos
2. REPORTAR resultado: DONE | DONE_WITH_CONCERNS | BLOCKED
3. RETORNAR — no continuar en bucle ni lanzar sub-agentes adicionales
```

**Por qué**: las skills de alto impacto (overnight-sprint, code-improvement-loop, adversarial-security, etc.) tienen bucles de orquestación que, activados íntegramente por un subagente, generan runs en cascada fuera de control.

**Detección de contexto subagente**: tarea vía `Task` tool, env `SAVIA_SUBAGENT=1`, o flag `--subagent` → aplicar este guard. **Skills con este guard**: adversarial-security, code-improvement-loop, consensus-validation, dag-scheduling, overnight-sprint, spec-driven-development, tdd-vertical-slices, verification-lattice.

## Handback Obligation — SE-332

Instancia autónoma bloqueada **escala a su padre inmediato, un nivel a la vez**; toda cadena termina en manual **POR CONSTRUCCIÓN**. Resolución: `scripts/handback-resolve.sh`. Handback **reference-first** (`contexto_ref` solo rutas), `termination_reason: handback` (exit 6), `handback_to` en audit. Cadena por modo y schema: `agent-handoff-protocol.md`, `terminal-state-protocol.md`, spec SE-332.

## Doble opt-in para skills autónomas — SPEC-186

Era 199 Wave 1. Toda skill autónoma exige **dos confirmaciones independientes** en cada invocación: variable de entorno persistente Y flag `--confirm-autonomous`. Helper canónico:
```
bash scripts/savia-double-optin-check.sh --skill <nombre> --confirm-autonomous
```
Detalle completo (mapeo skill→variable, auditoría, bypass de tests, exit codes): ver `docs/rules/domain/double-optin-protocol.md`. Modos L2+: `maker-checker-protocol.md` + `loop-verify.sh`.

## Dual Pool — Proposal vs Result State (SE-235)
Proposal = rama `agent/*` o nido no mergeado. Result = en main con PR aprobado humano. Ver `SE-235-dual-pool-proposal-result.md`.
