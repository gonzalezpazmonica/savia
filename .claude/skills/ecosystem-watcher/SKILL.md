---
layer: peripheral
name: ecosystem-watcher
description: Usar una vez al mes para detectar cambios relevantes en el ecosistema de herramientas externas.
allowed-tools: [Read, Bash, Write, WebFetch]
metadata:
  # --- metadata.savia.* (SE-333) ---
  savia.agent: tech-research-agent
  savia.maturity: stable
  savia.category: research
  savia.context: fork
  savia.disable-model-invocation: false
  savia.priority: low
  savia.summary: "Monthly ecosystem intelligence. Tracks awesome-claude-code, awesome-agent-skills, awesome-mcp-servers, anthropics/skills, github/spec-kit, modelcontextprotocol/servers and Claude/OpenCode changelogs. Generates output/research-skills-update-{YYYY-MM}.md with classified signals. Read-only — no autonomous PRs."
  savia.tags: "watch, monthly, intelligence, awesome, cron"
  savia.user-invocable: True
---

# Skill: Ecosystem Watcher

> Vigilancia continua del ecosistema. Sin esto, cada vez que Savia necesita "estado del arte" alguien tiene que rehacer la investigación desde cero. SPEC-146.

## When to use

- Cron mensual (1º de mes 09:00 UTC) vía GitHub Action.
- Manual: cuando se quiere ver qué ha cambiado desde el último snapshot.
- Tras releases mayores del ecosistema (Claude Code update, OpenCode major).

## Inputs

- Watch list: `docs/rules/domain/ecosystem-watch-list.yaml`.
- Último snapshot timestamp: leído de `.savia-memory/ecosystem-snapshots/last-run.txt`.
- Endpoints propios para la comprobación PQC: `.savia-memory/pqc-endpoints.txt` (o `PQC_ENDPOINTS_FILE`), un `host[:puerto]` por línea, `#` para comentarios. Configuración local gitignored: nunca hosts en el repo; solo endpoints de Savia, nunca de terceros.

## Alcance de la comprobación PQC de endpoints

- **En CI (GitHub Actions, `GITHUB_ACTIONS` o `CI` definidas): no aplicable.** Los endpoints son privados y locales; el runner no los tiene y no se suben ni al repo ni a secretos. El informe lo dice («no aplicable en CI: los endpoints son locales») y `Stats` muestra `pqc endpoints: no aplicable en CI`; nunca cuenta como comprobada.
- **En local con fichero y entradas válidas: comprobada.** `Stats` muestra `pqc endpoints checked: N`.
- **En local sin fichero o sin entradas válidas: no evaluado.** `Stats` muestra `pqc endpoints: no evaluado`; nunca un `checked: 0` que parezca verde.
- **Automatización local: no existe ninguna.** Hoy solo `.github/workflows/ecosystem-watcher.yml` invoca `run-watch.sh`; ningún timer, due-run ni tarea de automations lo lanza en local. Por tanto la parte de endpoints solo se evalúa cuando una persona ejecuta el guion a mano en su máquina. No se crea ningún timer: añadir una tarea mensual local es decisión de la operadora.

## Workflow

1. **Cargar watch list** YAML con repos + docs.
2. **Para cada repo GitHub**:
   - `gh api repos/{owner}/{name}/commits?since={last_run}` → contar commits.
   - `gh api repos/{owner}/{name}/releases` → listar releases nuevos.
   - Guardar snapshot en `.savia-memory/ecosystem-snapshots/{slug}-{YYYY-MM}.md`.
3. **Para cada docs URL**:
   - `WebFetch` la URL.
   - Diff contra snapshot anterior si existe.
4. **Clasificar señales**:
   - **High**: cambios que tocan algún spec PROPOSED (cross-ref con `docs/propuestas/`).
   - **Medium**: relevantes sin acción inmediata.
   - **Low**: ruido informativo.
5. **Comprobación PQC** (reutiliza este vigilante, sin timer propio): solo en local (ver «Alcance»), para cada endpoint propio, `bash scripts/tls-security-check.sh --host H --port P --pqc-only` y anotar la clase del grupo TLS 1.3 negociado (`hibrido` / `clasico` / `no_determinado`). `clasico` se marca «revisar»; `no_determinado` lleva su motivo y nunca se lee como clásico. Seguimiento de versiones de rustls, aws-lc-rs y OpenSSL (ML-KEM por defecto) mediante sus repos en la watch list.
6. **Generar informe** `output/research-skills-update-{YYYY-MM}.md`.
7. **Anotar** una línea en `output/ecosystem-watcher-history.jsonl`.

## Fail-safe

- Repo inaccesible → log warning + skip, no abortar.
- Rate-limit GitHub → retry con backoff exponencial, máx 3 intentos.
- Snapshot corrupto → regenerar desde cero, marcar en informe.

## Output schema

```markdown
# Ecosystem watch — YYYY-MM

## High signal (acción recomendada)
- [repo/source]: descripción + ref a SPEC afectado

## Medium signal (informativo)
- ...

## Low signal (ruido)
- ...

## TLS postcuántico (endpoints propios)
- host:puerto — hibrido|clasico|no_determinado

## Stats
- repos checked: N
- repos failed: N
- docs checked: N
```

## Anti-patterns

- **NO** abrir PRs automáticos basados en hallazgos.
- **NO** modificar specs PROPOSED — solo cross-reference.
- **NO** consumir tokens de Claude para clasificación si un regex/grep funciona.

## Acceptance Criteria

Ver `docs/propuestas/SPEC-146-awesome-repos-monthly-watcher.md`.
