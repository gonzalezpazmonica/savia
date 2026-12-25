---
context_tier: L3
token_budget: 1077
usage: reference-only
dormant_since: "2026-06-24"
review_note: "Quarterly review 2026-Q2"
---

# Agent Permission Levels — 5-Tier Access Control

> Complementa agent-policies.yaml con niveles granulares por agente.

## 5 Niveles

| Nivel | Nombre | Tools | Puede escribir | Puede ejecutar | Ejemplo |
|-------|--------|-------|----------------|----------------|---------|
| L0 | Observer | Read, Glob, Grep | No | No | reflection-validator, coherence-validator |
| L1 | Analyst | Read, Glob, Grep, Bash(readonly) | No | Solo queries | architect, business-analyst |
| L2 | Writer | Read, Write, Edit, Glob, Grep | Si (proyecto) | No | tech-writer, visual-digest |
| L3 | Developer | Read, Write, Edit, Bash, Glob, Grep | Si (proyecto) | Si (build, test) | dotnet-developer |
| L4 | Operator | Read, Write, Edit, Bash, Glob, Grep, Task | Si (todo) | Si (todo) | commit-guardian |

## Restricciones por nivel

### L0 — Observer
- Solo lectura de ficheros y busqueda; no puede modificar nada ni ejecutar comandos bash

### L1 — Analyst
- Lectura + bash readonly (git log, git diff, wc); bash bloqueado para escritura

### L2 — Writer
- Puede crear y editar ficheros; no puede ejecutar bash

### L3 — Developer
- Acceso completo a Read, Write, Edit, Bash
- Bash permitido: build, test, format, lint
- Bash bloqueado: git push, git merge, deploy, rm -rf
- Scope limitado a paths del proyecto activo

### L4 — Operator
- Acceso completo incluido Task (invocar subagentes)
- Sigue sujeto a autonomous-safety.md (nunca merge/deploy)

## Asignacion por agente

| Agente | Nivel | Justificacion |
|--------|-------|---------------|
| reflection-validator | L0 | Solo valida |
| coherence-validator | L0 | Solo verifica |
| architect | L1 | Analiza, no implementa |
| business-analyst | L1 | Analiza reglas |
| diagram-architect | L1 | Analiza diagramas |
| security-auditor | L1 | Audita |
| code-reviewer | L1 | Revisa |
| drift-auditor | L1 | Audita drift |
| azure-devops-operator | L1 | Queries Azure DevOps |
| visual-qa-agent | L1 | Analiza screenshots |
| meeting-risk-analyst | L1 | Analiza riesgos |
| meeting-confidentiality-judge | L1 | Juzga confidencialidad |
| confidentiality-auditor | L1 | Audita |
| model-upgrade-auditor | L3 | Audita |
| tech-writer | L2 | Escribe docs |
| sdd-spec-writer | L3 | Escribe specs |
| meeting-digest | L4 | Escribe digests; delega en sus dos jueces |
| visual-digest | L2 | Escribe digests |
| pdf-digest | L3 | Escribe digests |
| word-digest | L3 | Escribe digests |
| excel-digest | L3 | Escribe digests |
| pptx-digest | L3 | Escribe digests |
| memory-agent | L3 | Escribe memoria |
| dotnet-developer | L3 | Implementa codigo |
| typescript-developer | L3 | Implementa codigo |
| yema | L3 | Ejecutora por contratos (SE-496) |
| codex | L3 | Proveedor independiente: revisora y ejecutora acotada (SE-496) |
| savia-worker | L3 | Worker headless del plan intensivo (SE-496) |
| frontend-developer | L3 | Implementa codigo |
| java-developer | L3 | Implementa codigo |
| python-developer | L3 | Implementa codigo |
| go-developer | L3 | Implementa codigo |
| rust-developer | L3 | Implementa codigo |
| php-developer | L3 | Implementa codigo |
| ruby-developer | L3 | Implementa codigo |
| mobile-developer | L3 | Implementa codigo |
| cobol-developer | L3 | Asiste con legacy |
| terraform-developer | L3 | IaC (nunca apply) |
| test-engineer | L3 | Escribe y ejecuta tests |
| security-defender | L3 | Propone patches |
| security-attacker | L3 | Ejecuta scans |
| pentester | L3 | Testing dinamico |
| web-e2e-tester | L3 | Tests E2E |
| feasibility-probe | L3 | Prototipa |
| commit-guardian | L4 | Orquesta pre-commit |
| dev-orchestrator | L4 | Orquesta dev sessions |
| test-runner | L4 | Orquesta test pipeline |
| frontend-test-runner | L4 | Orquesta tests frontend |
| infrastructure-agent | L4 | Orquesta infra |
| security-guardian | L4 | Orquesta security |
| legal-compliance | L3 | Ejecuta scripts de consulta legal |
| context-dome-manager | L4 | Orquesta cúpulas y delega |
| recommendation-tribunal-orchestrator, truth-tribunal-orchestrator | L4 | Convocan jueces |

## Frontmatter del agente

Anadir campo `permission_level:` al frontmatter:

```yaml
---
name: dotnet-developer
permission_level: L3
tools: [Read, Write, Edit, Bash, Glob, Grep]
---
```

## Validacion

Script `scripts/validate-agent-permissions.sh` verifica las tools del agente contra su nivel declarado (el nivel es un máximo):

- Tool **por encima** del nivel (exceso) = ERROR, exit 1, con agente y tool.
- Tool del nivel no declarada = WARNING (tener menos es válido).
- Excesos pendientes de decisión: línea base **transitoria** `docs/agent-permissions-excess-baseline.txt`, una entrada `agente tool responsable AAAA-MM-DD` por línea. Sin responsable o fecha válida = ERROR. Pasada la fecha la entrada deja de absorber el exceso y el validador falla. Solo decrece: una entrada que ya no es exceso falla como *stale*; el test `tests/test-validate-agent-permissions-excess.bats` fija el conjunto autorizado (solo subconjuntos) y la fecha máxima; una entrada duplicada es ERROR. Un exceso nuevo nunca se absorbe. Resolver un caso = subir el nivel o quitar la tool, y borrar la línea. Estado a 2026-11-11: la línea base está **vacía**. Los 25 excesos se resolvieron según uso real (decisión de la operadora): nivel subido donde el procedimiento del agente usa la tool, tool retirada donde no. El test deja el conjunto autorizado vacío: no se admite ninguna entrada nueva.
- El frontmatter se lee como YAML real (fail-closed): YAML inválido, claves duplicadas, `tools:` ausente (hereda todas) o valores de mapa que no son booleanos = ERROR; lista de tools vacía = ERROR (ambigua). Sin `permission_level` = WARNING y se evalúa como L0. Directorio inexistente = ERROR.
- Permisos implícitos: `memory:` activa `Read`, `Write` y `Edit` en Claude Code, así que cuentan contra el nivel (un L0/L1 con memoria es exceso). `Agent` es el nombre actual de `Task` (mismo nivel, L4) y `Tool(args)` cuenta como `Tool`. También se validan los agentes de subdirectorios (`.md` que abren con frontmatter).
- L2 y Bash: el validador no distingue un Bash de solo lectura; en L2 todo `Bash` es exceso. Si un agente L2 lo necesita, la decisión es subir a L3 o quitarlo.
- La CI de cada PR ejecuta el validador y sus dos suites (paso «Agent permission levels gate» de `ci.yml`).

## Precedencia e integracion con agent-policies.yaml

1. autonomous-safety.md (inmutable, siempre prevalece)
2. permission_level del agente (maximo)
3. agent-policies.yaml del proyecto (solo puede restringir mas)
4. Runtime overrides (solo con confirmacion humana)

## Enforcement por sesión (SE-354)

Los niveles declarados se refuerzan en **código** (policy as code), no por
promesa al modelo, mediante el hook `permission-mode-gate.sh` (PreToolUse):

- `SAVIA_PERMISSION_MODE=read-only` → deniega (exit 2) las tools de escritura
  `Write`, `Edit`, `MultiEdit`, `NotebookEdit`, `apply_patch`, `create_file`,
  `modify_file` y, en Bash, **todo lo que no esté en la lista de
  consultas** (`scripts/lib/readonly_command_judge.py`): ficheros y texto
  (`ls`, `cat`, `grep`, `rg`, `find` sin `-exec`/`-delete`…), consultas de
  `git` y de `gh`. Opción desconocida o línea que no se puede analizar: bloqueo.
  Es el único juez de las órdenes de Bash, sin segundo filtro: si falta, falla,
  está vacío o cortado, o no responde a tiempo, el hook bloquea; para pasar, el
  juez tiene que salir con 0 y escribir el testigo `CONSULTA`.
  El registro actual (`Edit|Write|Bash`) no envía `NotebookEdit` ni `MultiEdit`
  al hook: en una sesión de Claude Code esas dos todavía no se bloquean.
  La lista, sus límites y cómo ampliarla (con prueba y por PR) están en SE-354.
- `SAVIA_PERMISSION_MODE=full` (default) → sin cambios de comportamiento.

Equivale a una sesión L0/L1 forzada por hook. Los agentes L2+ pueden optar a
ejecutar su trabajo en modo read-only (auditorías, consultas) sin riesgo de
mutación accidental.

Ref: SE-354 (`docs/specs/SE-354-readonly-permission-mode.spec.md`), inspirado en OpenClaw.
