# Guard de subagentes de solo lectura

> SE-146 (Subagent Scope Guard) lo decía en texto; este hook lo hace cumplir. PreToolUse, `.claude/hooks/subagent-readonly-guard.sh`, núcleo `.claude/hooks/lib/subagent_ro_guard.py`. Tests: `tests/hooks/test-subagent-readonly-guard.bats` y `tests/python/test_subagent_ro_guard.py`.

Origen: `subagent-read-only-guard.py` de davila7/claude-code-templates (MIT), leído, no instalado. Evaluación de la operadora del 2026-12-05, recomendación 2. Lo que cambia respecto al original: aquel bloquea a todos los subagentes; este solo a los de solo lectura, con la lista sacada de las cabeceras de los agentes.

## Qué hace

Con la llamada de un subagente (el payload trae `agent_id` y `agent_type`):

| Subagente | Write, Edit, MultiEdit, NotebookEdit | Bash |
|---|---|---|
| De solo lectura | denegado | denegado salvo que toda orden sea una lectura conocida |
| Con permiso de escritura | pasa | pasa |
| Revisor con `read_only_except` | pasa solo en esas rutas (Write y Edit) | como el de solo lectura |
| Tipo sin fichero de agente (integrado, plugin) | pasa | pasa |
| Sesión principal (sin `agent_id` ni `agent_type`) | pasa | pasa |

La denegación va en JSON `permissionDecision: deny`, con el motivo y la instrucción de devolver el hallazgo a quien lanzó al subagente (Handback, SE-332).

## Quién es de solo lectura

Se deriva de `.claude/agents/<agent_type>.md`; no hay lista aparte que mantener:

1. `tools:` declara solo Read, Glob y Grep (lista en línea, en bloque o mapa `read: true`). Hoy son los jueces del Tribunal de la Verdad, el de Recomendación y la Corte de Revisión: p. ej. `security-judge`, `spec-judge`, `concession-judge`, `completeness-judge`.
2. Un agente con `tools:` mayor y una cabecera `read_only_except: [glob, ...]` cuenta como de solo lectura salvo escritura en esos globs, relativos a la raíz del proyecto. Es la vía de CRIT-035 («los revisores se lanzan con capacidad de escribir su informe»): el revisor declara `read_only_except: [output/reviews/*.md]` y escribe su informe, nada más. La ruta se resuelve con enlaces simbólicos y debe caer bajo la raíz; `..` y enlaces no la sacan de ahí. MultiEdit y NotebookEdit nunca pasan por esta vía. Ningún agente actual declara `read_only_except`: añadirla es decisión de quien mantiene ese agente.
3. Los agentes con Bash pero sin herramientas de escritura (`code-reviewer`, `drift-auditor`, `architect`, `security-auditor`, `test-runner`…) no entran: necesitan Bash para compilar, escanear o correr tests, y una lista de lecturas conocidas los rompería. Cerrar ese tramo exige decidir para cada uno qué órdenes puede ejecutar; queda como propuesta.

## Bash: se enumeran las lecturas, no las escrituras

Una orden pasa solo si cada comando (incluidos los de `$(...)`, `sh -c`, `eval`) es una lectura conocida con argumentos seguros: `cat ls head tail wc stat du diff nl pwd echo printf jq grep sort find rg cut tr test …`, `git` con `-C` y un subcomando de lectura (`log diff show status blame ls-files rev-parse merge-base rev-list …`), `gh pr|issue|run view|list|diff|checks|status`, y `timeout`/`time`/`nice` delante de una de ellas. Se deniega cualquier otra cosa: redirección a fichero (salvo `/dev/null`), asignación de entorno antes de la orden, programa dinámico o con ruta (`./cat`), `sort -o`, `find -delete|-exec`, `rg --pre`, `git -c`, `git --output`, `gh --web`, `bash script.sh`. El análisis reutiliza el del guard de cúpulas (`dome_guard.py`), con su mismo límite léxico.

## Fallo cerrado

Se niegan las escrituras del subagente cuando:

- trae `agent_id` y `agent_type` falta, está vacío o no es texto;
- `agent_type` tiene caracteres fuera de `[A-Za-z0-9_.-]` (nada de rutas);
- falta el directorio de agentes, o la cabecera del agente existe pero no se entiende;
- el tipo no tiene fichero pero acaba en `-judge`, `-auditor` o `-reviewer` (se trata como revisor);
- falla `python3` o el propio núcleo.

Sin fichero y sin ese sufijo (`general-purpose`, `Explore`, agentes de plugins) el tipo pasa: no se puede saber que debería estar en la lista.

## OpenCode

El puente de `savia-gates` ejecuta los hooks de `settings.json`, así que este hook corre también allí, pero el motor no entrega la identidad del subagente en `tool.execute.before` (solo `sessionID`): la llamada llega sin `agent_type` y cuenta como sesión principal. No hay gemelo nativo en TypeScript y no se escribe uno a ciegas (los guards TS y bash divergen, `ts-guard-ports-diverge`). Paridad real exige que el plugin resuelva `sessionID` → agente; pendiente. Hasta entonces el guard solo protege en Claude Code.

## Límites conocidos

- No cubre herramientas MCP con efecto de escritura. Un subagente de solo lectura no las declara en `tools:`, pero el hook no lo comprueba.
- `git diff` o `git status` con `textconv` o `fsmonitor` configurados en el repo ejecutan el programa configurado.
- Un subagente sin tipo legible que sí es de escritura queda bloqueado (fallo cerrado, por diseño).
- Aplicar el guard a los agentes con Bash y sin herramientas de escritura queda como propuesta (punto 3 de arriba).

## Registro

Registro en `.claude/settings.json` (matcher `Edit|Write|MultiEdit|NotebookEdit|Bash`), fila en `hooks/routing-pretooluse.tsv` (generada por `scripts/dispatch-table.py write`), entrada en `.claude/hooks/README.md` y en `tests/hooks/critical-hooks.txt`. El test bats debe añadirse al paso de CI de hooks de `.github/workflows/ci.yml`, como los de `dome-guard`.
