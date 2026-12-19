---
spec_id: SPEC-146
title: Watcher mensual de excellent-* repos y upstream tooling (skill-creator, spec-kit, MCP servers)
status: IMPLEMENTED
implementation_pr: 767
implementation_date: "2026-05-23"
slices_done: "1"
origin: Investigación 2026-05-23 (P10). El ecosistema (Claude Code, OpenCode, MCP, excellent-claude-code, excellent-agent-skills, excellent-mcp-servers) cambia semanalmente. Sin watcher, Savia re-pide investigación manual cada 3 meses.
severity: Baja — vigilancia continua, no urgencia.
effort: ~4h (S) — cron + diff + report skill.
priority: P10 — automatiza inteligencia competitiva.
confidence: alta
bucket: Q2 2026
related_specs:
  - SPEC-141 (MCP catalog — el watcher recomienda nuevos servers)
  - SPEC-143 (SKILL.md conformance — el watcher detecta cambios en la spec)
  - SPEC-144 (speckit aliases — el watcher detecta nuevos commands)
  - SPEC-145 (skill-creator/mcp-builder — el watcher detecta updates)
---

# SPEC-146 — excellent Repos Monthly Watcher

## Why

La investigación 2026-05-23 (research-tendencias-workspaces-agentes-2026-20260523.md) tuvo que rehacerse desde cero porque no hay vigilancia continua. Cada vez que se quiere "estado del arte", alguien (humano o agente) tiene que arrancar de nuevo. Es desperdicio.

Los recursos vigilados deberían ser los que cambian con relevancia para Savia:

- `hesreallyhim/excellent-claude-code` — índice curado, suele aparecer 1-2 entries/semana.
- `VoltAgent/excellent-agent-skills` — >1000 skills, deltas semanales.
- `punkpeye/excellent-mcp-servers` — >22k servers listados.
- `anthropics/skills` — skill-creator/mcp-builder/webapp-testing, releases periódicas.
- `github/spec-kit` — releases de slash commands.
- `modelcontextprotocol/servers` — reference servers.
- `code.claude.com/docs/en/hooks` y `/skills` — changelog de la API.
- `opencode.ai/docs/changelog` — releases mensuales.

Un cron mensual barre los repos, calcula deltas vs el último snapshot, genera un informe en `output/research-skills-update-{date}.md`. Sin acciones automáticas — solo señalización.

## Scope

### Funcional

1. **Skill nueva `ecosystem-watcher`** (basada en patrón de `web-research`):
   - Input: lista de repos en config YAML.
   - Output: informe markdown con deltas vs último snapshot.

2. **Lista vigilada** (`docs/rules/domain/ecosystem-watch-list.yaml`):
   ```yaml
   repos:
     - github: hesreallyhim/excellent-claude-code
       interest: nuevos plugins/agents/skills
     - github: VoltAgent/excellent-agent-skills
       interest: catalog growth, top categorías
     - github: punkpeye/excellent-mcp-servers
       interest: nuevos servers con auth/oauth, filtrar SSRF
     - github: anthropics/skills
       interest: nuevos skills oficiales, releases
     - github: github/spec-kit
       interest: nuevos commands, breaking changes
     - github: modelcontextprotocol/servers
       interest: reference servers actualizados
   docs:
     - url: https://code.claude.com/docs/en/hooks
       interest: nuevos hook types, eventos
     - url: https://opencode.ai/docs/changelog
       interest: releases nuevos
   ```

3. **Cron mensual** vía `scheduled-messaging` skill o GitHub Action `ecosystem-watcher.yml` (cron `0 9 1 * *` — primer día del mes 09:00 UTC).

4. **Algoritmo**:
   - Para cada repo: `gh api repos/{owner}/{name}/commits?since={last_run}` cuenta commits, lista nuevos releases, lista nuevos topics.
   - Para cada docs: `WebFetch` la URL, diff contra snapshot en `.savia-memory/ecosystem-snapshots/{slug}-{date}.md`.
   - Generar informe `output/research-skills-update-{YYYY-MM}.md` con secciones:
     - **High signal**: cambios que afectan algún spec PROPOSED.
     - **Medium signal**: cambios relevantes sin acción inmediata.
     - **Low signal**: ruido informativo.

5. **Sin acciones automáticas**: el informe es input para revisión humana; no abre PRs ni issues.

### No funcional

- Tiempo de ejecución <10 min.
- Fail-safe: si un repo da error, log y continúa con el resto.
- Auditoría: cada run anota un line en `output/ecosystem-watcher-history.jsonl`.

## Design

### Estructura

```
.claude/skills/ecosystem-watcher/
├── SKILL.md
├── references/
│   └── watch-list-schema.md
└── scripts/
    └── run-watch.sh

docs/rules/domain/
└── ecosystem-watch-list.yaml

.github/workflows/
└── ecosystem-watcher.yml      # cron 0 9 1 * *

.savia-memory/
└── ecosystem-snapshots/
    ├── excellent-claude-code-2026-05.md
    ├── excellent-agent-skills-2026-05.md
    └── ...

output/
└── research-skills-update-2026-05.md     # informe mensual
```

### Script principal (esquema)

```bash
# scripts/run-watch.sh
since=$(date -d '1 month ago' +%Y-%m-%dT%H:%M:%S)
report="$OUTPUT/research-skills-update-$(date +%Y-%m).md"
for repo in $(yq '.repos[].github' "$LIST"); do
  fetch_diff "$repo" "$since" >> "$report"
done
for doc in $(yq '.docs[].url' "$LIST"); do
  fetch_doc_diff "$doc" >> "$report"
done
classify_signals "$report"
```

## Acceptance Criteria

- [ ] AC-01: Skill `ecosystem-watcher` con SKILL.md conforme.
- [ ] AC-02: Watch list YAML con ≥7 repos + ≥2 docs.
- [ ] AC-03: GitHub Action mensual (`0 9 1 * *`) creada y testeada con `workflow_dispatch`.
- [ ] AC-04: Primer informe generado en `output/research-skills-update-{YYYY-MM}.md` con secciones high/medium/low.
- [ ] AC-05: Snapshots persistidos en `.savia-memory/ecosystem-snapshots/` (gitignored si pesados, indexados en MEMORY.md).
- [ ] AC-06: Fail-safe: un repo inaccesible no rompe el run completo.
- [ ] AC-07: BATS test simula un run con 1 repo público real (rate-limited safe).

## Agent Assignment

- **Capa**: Infrastructure
- **Skills**: `web-research` (motor base), `ecosystem-watcher` (nueva), `scheduled-messaging`.

## Slicing

- **Slice 1** (2h) — Skill + watch-list + run-once manual.
- **Slice 2** (1h) — GitHub Action cron + snapshot storage.
- **Slice 3** (1h) — Clasificación de signals + tests BATS.

## Feasibility Probe

Slice 1: correr el watcher manualmente sobre 3 repos durante una semana, observar volumen de output. Si el informe es >2000 líneas → ajustar filtro de signals.

## Riesgos

- **Rate limits GitHub API**: mitigación — usar `gh api` con auth del workspace, cap a 5 repos/run si necesario.
- **Snapshot bloat**: `.savia-memory/ecosystem-snapshots/` puede crecer. Mitigación — TTL 6 meses, compresión gzip.
- **Falsa señal**: cambios cosméticos disparan alertas. Mitigación — Slice 3 clasifica heurísticamente "high signal" = changelog entry / new release / breaking.

## Enmienda 2026-12-01 (aprobada por la operadora en pregunta interactiva)

Motivo de la versión: decisión humana (propuesta A1 del análisis de ideas externas del 2026-11-29).

**Qué cambia.** El watcher vigila también el catálogo oficial de plugins de Anthropic, `anthropics/claude-plugins-official`, con una señal propia para cambios de licencia, permisos (hooks, `mcpServers`, `permissions`, `allowed-tools`, `.mcp.json`, `settings.json`) y telemetría en los manifiestos. No es un vigilante nuevo: el consumidor es el informe mensual `output/research-skills-update-{YYYY-MM}.md` que ya se genera.

**Mecanismo.**

- `docs/rules/domain/ecosystem-watch-list.yaml`: entrada del repo con `manifest_signals: true`.
- `scripts/ecosystem-marketplace-watch.sh <repo> <since>`: lista los commits de la ventana (máx. 30) y compara una instantánea del último commit anterior a `since` con la del más reciente. La instantánea reúne `.claude-plugin/marketplace.json`, los `plugin.json` que cambian entre los dos árboles (máx. 30) y los ficheros de hooks, MCP, settings y licencia por blob. Sin estado entre ejecuciones, para que funcione en el runner de la Action, que no conserva `.savia-memory/`.
- `scripts/ecosystem-manifest-signals.sh <anterior> <nuevo>`: diff con jq por clave. Agrupa por la primera clave sensible del camino, indexa las listas de plugins por `name` (reordenar no es señal) e ignora descripción y versión.
- `run-watch.sh` llama al guion para los repos con `manifest_signals: true`.

**Criterios de aceptación** (`tests/test-ecosystem-watcher-plugins.bats`, con `gh` simulado y sin red):

- [ ] AC-E1: el informe lista los commits y las releases de la ventana del repo.
- [ ] AC-E2: un manifiesto de fixture con un `hooks` nuevo produce la señal «permisos».
- [ ] AC-E3: no se instala ningún plugin. Solo hay lecturas `gh api`, y los guiones no contienen órdenes de instalación.

**Límites conocidos.** La señal es léxica sobre las claves y no lee el código de los hooks: una llamada de telemetría escondida en un script de hook solo aparece como «permisos: añadido/cambiado» del fichero. Si la API trunca cualquiera de los dos árboles, el informe lo dice y no da señales de ficheros, porque compararlos daría «añadido» o «eliminado» falsos. Cuentan como ficheros de hooks todos los que cuelgan de un directorio `hooks*` del plugin (`hooks/scripts/…`, `hooks-handlers/…`); un plugin llamado `hooks-…` no es señal por su nombre.
