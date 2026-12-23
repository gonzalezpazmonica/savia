---
name: mcp-recommend
description: >
  Recommend MCP servers based on team profile, project stack, and workflow needs.
argument-hint: "[--stack dotnet|python|node] [--role pm|dev|qa]"
allowed-tools: [Read, Glob, Grep, "Bash(bash scripts/mcp-security-audit.sh --osv:*)"]
model_tier: fast
context_cost: low
tier: core
---

# /mcp-recommend — MCP Recommendations

Recommend MCP servers based on your team profile and project stack.

## Usage

- `/mcp-recommend` — Auto-detect stack and suggest MCPs
- `/mcp-recommend --stack dotnet` — Recommendations for .NET projects
- `/mcp-recommend --role pm` — Recommendations for PM workflows

## Behavior

```
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
🔌 /mcp-recommend — MCP Suggestions
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
```

1. Detect project stack from files (language pack detection)
2. Read user profile for role
3. Match against curated MCP catalog
4. Present prioritized recommendations
5. Before enabling any `npx`/`uvx` MCP, run the malware check below

## Comprobación de malware antes de habilitar (SE-443 S2)

Antes de dar por buena la instalación de un MCP `npx`/`uvx`, o de escribir su
configuración, fija la versión exacta que se va a instalar (si no la hay, pídesela
a la persona) y ejecuta desde la raíz del repo, sin las opciones `-y`:

```bash
bash scripts/mcp-security-audit.sh --osv <npx|uvx> <paquete@versión>
```

| Salida | Qué hacer |
|---|---|
| 0 | Sin avisos `MAL-*` en OSV: continuar, instalando esa misma versión |
| 1 | NO habilitar. Nombrar el aviso `MAL-*` a la persona |
| 2 | No se pudo comprobar: decir el motivo y no continuar sin confirmación expresa de la persona |

Solo consulta OSV con el nombre y la versión públicos, y deja recibo. Un MCP que no
es `npx`/`uvx` (URL, contenedor) queda fuera del chequeo: decirlo, no darlo por
limpio. Un paquete aún no marcado en OSV (typosquatting reciente) sale limpio.

## Curated MCP Catalog

### Essential (All teams)

| MCP | Purpose | Install |
|---|---|---|
| **Context7** | Up-to-date library docs (prevents hallucinated APIs) | `npx -y @upstash/context7-mcp@4.9.1` |
| **DeepWiki** | GitHub repo documentation and analysis | `npx -y deepwiki-mcp@<versión>` |

### Development

| MCP | Purpose | Best for |
|---|---|---|
| **Playwright** | Browser automation, UI testing, screenshots | Frontend, E2E |
| **Excalidraw** | Architecture diagrams from prompts | All dev teams |
| **Docker** | Container management | Microservices |
| **PostgreSQL/MySQL** | Direct database queries | Backend |

### PM / Scrum

| MCP | Purpose | Best for |
|---|---|---|
| **Slack** | Team notifications and search | All teams |
| **GitHub** | PR, issues, project boards | GitHub-hosted projects |
| **Linear** | Issue tracking integration | Linear users |
| **Notion** | Documentation sync | Notion users |

### Observability

| MCP | Purpose | Best for |
|---|---|---|
| **Sentry** | Error tracking, bug creation | Production apps |
| **Grafana** | Dashboard queries | Monitored services |

## Stack-Specific Recommendations

| Stack | Primary MCPs |
|---|---|
| .NET | Context7, Docker, Playwright |
| Python | Context7, Docker, PostgreSQL |
| Node/TypeScript | Context7, Playwright, Excalidraw |
| Go/Rust | Context7, Docker |

## Output

Table with: MCP name, relevance score, install command, and rationale.
