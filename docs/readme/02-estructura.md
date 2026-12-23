# Estructura del Workspace

> **Nota:** El directorio raíz del workspace (`~/savia/`) **es** el repositorio. Se trabaja siempre desde la raíz. El `.gitignore` gestiona qué queda privado (proyectos reales, credenciales, configuración local).

```
~/savia/                        ← Raíz de trabajo Y repositorio GitHub
├── CLAUDE.md                    ← Punto de entrada del AI coding assistant (≤150 líneas)
├── .claudeignore                ← Excluye worktrees y languages de carga automática
├── .gitignore                   ← Privacidad: proyectos reales, secrets, local config
├── docs/SETUP.md                ← Guía de configuración paso a paso
├── README.md / README.en.md     ← Documentación principal (ES/EN)
│
├── .claude/
│   ├── settings.local.json      ← Permisos del AI coding assistant (git-ignorado)
│   │
│   ├── commands/                ← 360+ slash commands
│   │   ├── help.md              ← /help — catálogo + primeros pasos
│   │   ├── sprint-status.md ... ← Sprint y Reporting (10)
│   │   ├── pbi-decompose.md ... ← PBI y Discovery (6)
│   │   ├── spec-generate.md ... ← SDD (5)
│   │   ├── pr-review.md ...     ← Calidad y PRs (4)
│   │   ├── team-onboarding.md ..← Equipo (3)
│   │   ├── infra-detect.md ...  ← Infraestructura (7)
│   │   ├── diagram-generate.md..← Diagramas (4)
│   │   ├── pipeline-status.md ..← Pipelines CI/CD (5)
│   │   ├── repos-list.md ...   ← Azure Repos (6)
│   │   ├── debt-track.md ...    ← Governance (5: deuda técnica, DORA, dependencias, retro actions, riesgos)
│   │   ├── legacy-assess.md ... ← Legacy & Capture (3: legacy assess, backlog capture, release notes)
│   │   ├── project-audit.md ... ← Project Onboarding (5: audit, release-plan, assign, roadmap, kickoff)
│   │   ├── wiki-publish.md ...  ← DevOps Extended (5: wiki, testplan, security alerts)
│   │   ├── inbox-check.md ...   ← Mensajería e Inbox (6: WhatsApp, Nextcloud Talk, voice inbox)
│   │   ├── notify-slack.md ...  ← Conectores (12: Slack, GitHub, Sentry, GDrive, Linear, Atlassian, Notion, Figma)
│   │   ├── context-load.md      ← Utilidades
│   │   └── references/          ← Ficheros de referencia (no se cargan como commands)
│   │       ├── command-catalog.md
│   │       ├── spec-template.md
│   │       └── ... (11 ficheros)
│   │
│   ├── agents/                  ← 83 subagentes especializados
│   │   ├── business-analyst.md
│   │   ├── architect.md
│   │   ├── code-reviewer.md
│   │   ├── commit-guardian.md
│   │   ├── security-guardian.md
│   │   ├── test-runner.md
│   │   ├── sdd-spec-writer.md
│   │   ├── infrastructure-agent.md
│   │   ├── diagram-architect.md ← Análisis arquitectónico de diagramas
│   │   ├── dotnet-developer.md  ← + 10 developers por lenguaje
│   │   └── ...
│   │
│   ├── skills/                  ← 38 skills reutilizables
│   │   ├── azure-devops-queries/
│   │   ├── sprint-management/
│   │   ├── capacity-planning/
│   │   ├── time-tracking-report/
│   │   ├── executive-reporting/
│   │   ├── product-discovery/
│   │   ├── pbi-decomposition/
│   │   ├── team-onboarding/
│   │   ├── spec-driven-development/
│   │   │   └── references/      ← Templates, matrices, patrones de equipo
│   │   ├── diagram-generation/  ← Generación de diagramas (Draw.io, Miro, Mermaid)
│   │   │   └── references/      ← Plantillas Mermaid, shapes, boards
│   │   ├── diagram-import/      ← Importación de diagramas → Features/PBIs/Tasks
│   │   │   └── references/      ← Mapping, templates PBI, validación reglas negocio
│   │   └── azure-pipelines/     ← CI/CD con Azure Pipelines (YAML templates, stages)
│   │       └── references/      ← Templates YAML, patrones de stages multi-entorno
│   │
│   └── rules/                   ← Reglas modulares
│       ├── pm-config.md         ← Constantes Azure DevOps (auto-cargado)
│       ├── pm-workflow.md       ← Cadencia Scrum e índice de categorías (auto-cargado)
│       ├── github-flow.md       ← Branching, PRs, releases, tags (auto-cargado)
│       ├── command-ux-feedback.md ← Estándares de feedback UX (auto-cargado)
│       ├── command-validation.md← Pre-commit: validar commands (auto-cargado)
│       ├── file-size-limit.md   ← Regla 150 líneas (auto-cargado)
│       ├── readme-update.md     ← Regla 12: actualizar READMEs (auto-cargado)
│       ├── language-packs.md    ← Tabla de 16 lenguajes (auto-cargado)
│       ├── agents-catalog.md    ← Tabla de 83 agentes (auto-cargado)
│       ├── context-health.md   ← Gestión de contexto y output-first (auto-cargado)
│       ├── domain/              ← Reglas por dominio (bajo demanda, excluidas de auto-carga)
│       │   ├── infrastructure-as-code.md
│       │   ├── confidentiality-config.md
│       │   ├── messaging-config.md
│       │   ├── environment-config.md
│       │   ├── connectors-config.md
│       │   ├── diagram-config.md
│       │   ├── azure-repos-config.md
│       │   └── mcp-migration.md
│       └── languages/           ← Convenciones por lenguaje (bajo demanda)
│           ├── csharp-rules.md
│           ├── dotnet-conventions.md
│           └── ... (21 ficheros para 16 lenguajes)
│
├── docs/                        ← Metodología, guías, secciones README
│   ├── readme/ (13 secciones ES)
│   ├── readme_en/ (13 secciones EN)
│   ├── best-practices-claude-code.md
│   ├── guia-incorporacion-lenguajes.md
│   ├── ADOPTION_GUIDE.md / .en.md
│   └── ...
│
├── projects/                    ← Proyectos reales (parte git-ignorados)
│   ├── savia-mobile-android/    ← App Android + Bridge (publicado)
│   ├── proyecto-alpha/          ← Ejemplo: CLAUDE.md, equipo.md, specs/
│   └── sala-reservas/           ← Proyecto de test con mock data
│
├── scripts/
│   ├── savia-bridge.py          ← Servidor HTTPS Bridge para Savia Mobile
│   ├── savia-bridge.service     ← Servicio systemd del Bridge
│   ├── azdevops-queries.sh      ← Queries a Azure DevOps REST API
│   ├── test-workspace.sh        ← Validación de estructura del workspace
│   └── validate-commands.sh     ← Validación estática de slash commands
│
└── output/                      ← Informes generados (git-ignorado)
    ├── sprints/
    ├── reports/
    └── agent-runs/              ← Logs de ejecuciones de agentes
```

---

## `.claudeignore`

Fichero que controla qué directorios **no se cargan en el contexto** del AI coding assistant:

- `.claude/worktrees/` — Claude Code / OpenCode crean copias del workspace por sesión; sin excluirlas, saturan el contexto
- `docs/rules/languages/` — 21 ficheros de convenciones (6.900+ líneas) que se cargan bajo demanda cuando un agente los necesita

> Sin `.claudeignore`, el contexto auto-cargado supera los límites y todos los slash commands fallan con "Prompt is too long".
