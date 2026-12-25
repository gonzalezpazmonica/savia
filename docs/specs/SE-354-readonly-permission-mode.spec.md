# SE-354 — Read-Only Permission Mode: sesión de consulta sin tools de mutación

**Status:** APPROVED (2026-08-31, operadora grant merge sesión nocturna)
**Fecha:** 2026-08-31
**Área:** Seguridad / Policy-as-code
**Fuente de inspiración:** OpenClaw 2.0 (permission modes: read-only omite edit/write/apply_patch; policy as code)
**Criterio humano aplicable:** CRIT-001

---

## Objetivo

Añadir un **modo de permiso read-only** que **omite** las tools de mutación
(`Edit`, `Write`, `apply_patch`, `Bash` con flags destructivos) a nivel de
sesión — denegación **estructural**, no promesa al modelo. Cuando el modo está
activo, esas tools **no existen** para esa sesión, y el denial se enuncia en
código (hook), no en el system prompt.

## Contexto

OpenClaw implementa "policy as code": una sesión `read-only` **no tiene** las
tools de mutación registradas, el exec resuelve a deny en el call boundary, y
`full` requiere `operator.admin`. Savia tiene gates por regex de comando
(SE-266: bloquea `git reset --hard`, `rm -rf`, etc.) — correctos pero **reactivos
por comando**, no modales por sesión. El gap: no existe "sesión de solo lectura"
donde la superficie de mutación simplemente no exista. Caso de uso inmediato:
sesiones de auditoría, review, o consulta (`/sprint-status`, research) donde
cualquier write es out-of-scope.

**Rechazo explícito (CRIT-001):** modo 100% local, implementado como hook +
settings por-sesión. Sin ningún servicio externo.

## Diseño

### 1. Modo por sesión

Variable `SAVIA_PERMISSION_MODE=read-only|full` (default `full`). Cuando es
`read-only`:

- `.claude/settings.json`: matcher de PreToolUse que **deniega** `Write`, `Edit`,
  `MultiEdit`, `Bash` con comandos de mutación, y llamadas a `git push/commit/merge`.
- Whitelist de excepción read-safe en `Bash`: `git status/log/diff/fetch`,
  `ls/cat/grep`, scripts de lectura (`.sh` de consulta).

### 2. Hook `permission-mode-gate.sh`

`scripts/permission-mode-gate.sh`:
- Lee `SAVIA_PERMISSION_MODE` de la sesión
- Si `read-only` y tool de mutación → **BLOQUEADO** (exit 2), mensaje con razón
- Si `read-only` y Bash no en whitelist read-safe → BLOQUEADO
- Log en `data/permission-denials.jsonl` (metadata-only, sin args/PII)

### 3. Modos de ejecución

- `full` — comportamiento actual (sin cambios)
- `read-only` — gate activo
- Integración: comandos de consulta (`/sprint-status`, `/weekly-report`) se
  pueden lanzar con `--read-only` explícito.

## Criterios de aceptación

- **AC-0** Modo `read-only`: `Write` y `Edit` denegadas por hook (exit 2)
- **AC-1** Modo `read-only`: `Bash` con `git push`/`rm` denegado
- **AC-2** Modo `read-only`: `Bash` con `git status`/`cat` permitido (exit 0)
- **AC-3** Modo `full`: ningún cambio de comportamiento (regresión cero en suite existente)
- **AC-4** Denials loggeados metadata-only (sin comandos completos con secrets)
- **AC-5** `--read-only` lanzable por comando con documentación en pm-workflow.md

## OpenCode Implementation Plan

### Bindings touched
- `scripts/permission-mode-gate.sh` (nuevo)
- `.claude/settings.json` (registro PreToolUse), `.opencode/hooks/` (symlink compartido)
- `docs/rules/domain/pm-workflow.md`, `docs/rules/domain/critical-rules-extended.md`

### Verification protocol
```bash
bats tests/bats/test-permission-mode.bats
SAVIA_PERMISSION_MODE=read-only bash scripts/permission-mode-gate.sh  # negativo
```

### Portability classification
- Hooks compartidos Claude/OpenCode; bash portable

## Trabajo futuro (fuera de scope)
- Rol ceilings multi-usuario (OpenClaw roles) — spec independiente
- Sandboxing real de ejecución — out of scope (necesita decisión de infra)
## Validación (ejecutada en esta sesión)

- `tests/bats/test-se354-permission-mode.bats`: 16 bats verdes
  - read-only: Write/Edit/MultiEdit bloqueadas (exit 2)
  - read-only: git status/diff, ls, cat permitidos (exit 0)
  - read-only: git push/commit/merge, mv bloqueados (exit 2)
  - full: Write y git push permitidos (exit 0)
  - fail-soft: JSON inválido / modo vacío / input vacío → exit 0

## Referencias

- OpenClaw: `docs/start/why-openclaw.md` (Policy as code, permission modes)
- Savia: SE-266 (agent-git-discipline), `docs/rules/domain/autonomous-safety.md`, CRIT-001

## Enmienda propuesta 2026-11-28: el L1 de los subagentes con Bash se cumple en ejecución

> **Estado de la enmienda: PROPOSED.** No cambia el estado de esta spec; vale cuando la operadora la apruebe y fusione la PR que la trae.
> Origen: análisis de davila7/claude-code-templates del 2026-11-28 (commit `0f656c8787`, MIT), pieza `hooks/security/subagent-read-only-guard.py`. Verificado en main 232c55af6.


**Motivo de la versión:** decisión humana — la operadora decidió el 2026-11-28, en pregunta interactiva: «Guard de solo lectura L1, tdd-gate rojo-verde, Nota de la puerta en Labs» (cita literal más abajo, en «Decisión de la operadora»).
### Decisión de la operadora (2026-11-28, pregunta interactiva)

> «Guard de solo lectura L1, tdd-gate rojo-verde, Nota de la puerta en Labs»

Esta enmienda cubre «Guard de solo lectura L1». El tdd-gate va en SE-540.

**Motivo de la versión:** decisión humana — 2026-11-28: «Guard de solo lectura L1, tdd-gate rojo-verde, Nota de la puerta en Labs» (la cita ya constaba arriba, en la pregunta interactiva).

### Por qué es una enmienda de esta spec

`docs/rules/domain/agent-permission-levels.md` define L1 como «Bash(readonly)» (línea 18) y nombra a esta spec como el refuerzo en código de los niveles («Enforcement por sesión (SE-354)»). Ninguna otra spec vigente gobierna el cumplimiento en ejecución de `permission_level`: SE-532 solo valida el dominio del campo, SE-533 dice que el destino conserva su nivel sin hacerlo cumplir y SPEC-SE-031 está archivada. Esta enmienda extiende el modo de solo lectura de la sesión entera al subagente L1 concreto.

### Choque con la congelación de autoridad (#1668)

La congelación del 2026-11-25 (`docs/ROADMAP.md`) prohíbe fases nuevas de autoridad hasta conectar las fusionadas. Esta enmienda **es una fase nueva de una pieza de autoridad**, aunque solo restringe (no concede ningún permiso) y tiene consumidor real desde el primer día. Que entre o no bajo la congelación lo decide la operadora en la revisión de la PR; esta spec no lo presupone. Si lo deja congelado, S0 (medición de solo lectura) puede hacerse igual porque no cambia ningún comportamiento.

### Problema (verificado en main 232c55af6)

1. **El «solo lectura» de L1 es una promesa del prompt.** `scripts/validate-agent-permissions.sh` comprueba en estático que un L1 no declare herramientas por encima de su nivel, pero nadie mira qué hace con Bash: `grep permission_level` en `.claude/hooks/` y `.opencode/plugins/` da 0. Hay **16 agentes L1 con Bash** en `.claude/agents/` (architect, azure-devops-operator, business-analyst, code-reviewer, coherence-judge, compliance-judge, confidentiality-auditor, diagram-architect, drift-auditor, factuality-judge, hallucination-fast-judge, hallucination-judge, pr-agent-judge, reconciler, security-auditor, visual-qa-agent) y **18 en `.opencode/agents/`** (los mismos más code-twin-agent y repetition-truth-judge).
2. **Tres agentes L1 ya escriben por procedimiento.** `confidentiality-auditor.md:136` firma con `confidentiality-sign.sh sign`; `reconciler.md:48` añade al timeline con `scripts/timeline-append.sh`; `security-auditor.md:38` ejecuta `scripts/poc-verify.sh` sobre una PoC. Con el guard activo, los tres se bloquearían. No es un fallo del guard: es un exceso de nivel que el validador estático no ve porque Bash cuenta como L1.
3. **El clasificador de esta spec deja pasar mutaciones.** `.claude/hooks/permission-mode-gate.sh:28-71` aplica primero una lista blanca por subcadena y después una lista negra, y lo que no casa con ninguna pasa. Medido con `SAVIA_PERMISSION_MODE=read-only`: `git push origin x` → 2; `git log -1; git push origin x` → **0**; `touch /tmp/f` → **0**; `find . -name x -delete` → **0**. Además JSON inválido o entrada vacía salen con 0 (`permission-mode-gate.sh:40-44`, fail-soft, con test que lo fija: `tests/bats/test-se354-permission-mode.bats:94-97`). No se puede reutilizar tal cual para L1.
4. **No hay port en OpenCode.** `permission-mode-gate.sh` está registrado en `.claude/settings.json:301` para Claude Code, pero no figura en `BEFORE_GUARDS` (`.opencode/plugins/lib/before-guards.ts:26-51`). En OpenCode el modo de solo lectura de esta spec no existe.
5. **No se sabe si el hook sabe qué agente llama.** `subagent-lifecycle.sh:13-14` lee `agent_type` y `agent_id` en otro evento; `repeat-tool-guard.sh:58` lee `agent_id` en PreToolUse. Nadie ha medido qué campos manda Claude Code 2.1.330 en PreToolUse dentro de un subagente, ni qué expone OpenCode al plugin.

### Qué se propone

- **E1 — Identidad del llamante (S0, medición).** Antes de escribir el guard se captura la entrada real de PreToolUse dentro de un subagente L1 en Claude Code 2.1.330 y en OpenCode (un hook de registro de solo metadatos, sin argumentos). Resultado: qué campo identifica al agente (`agent_type`, `agent_id` u otro) y si existe en los dos frontends. **Si no hay campo fiable en un frontend, ese frontend no recibe el guard** y la spec lo dice; no se infiere el agente del texto del prompt.
- **E2 — Guard L1 con lista blanca y cierre seguro.** Si E1 da un campo, un hook PreToolUse lee `permission_level` del agente desde su cabecera (YAML real, como el validador). Solo actúa en L1. Para `Bash`: cada orden de la línea (separada por `;`, `&&`, `||`, `|`) tiene que ser un programa de una lista cerrada de lectura (`git status|log|diff|show|rev-parse|ls-files`, `ls`, `cat`, `head`, `tail`, `wc`, `grep`, `rg` sin `--pre`, `jq`, `sort` sin `-o`, `diff`…), sin redirección de salida, sin sustitución de orden y sin `find -exec|-delete`. Lo que no se puede clasificar, una cabecera ilegible o un error del propio guard **bloquean**. `Write`, `Edit`, `MultiEdit` y `NotebookEdit` desde un L1: bloqueo.
- **E3 — Excepción de azure-devops-operator.** Su «solo queries» usa `curl` contra Azure DevOps (`azure-devops-operator.md:82`). Se le permite `curl` **solo** con método GET (sin `-X`/`--request` distinto de GET, sin `-d`, `--data*`, `-T`, `-F`, `-o`) contra el host de la organización configurada. Cualquier escritura sigue la Regla 3 (confirmar antes de escribir en Azure DevOps) y, con el guard, exige subir de nivel o pasar por un agente L3: el guard no la deja pasar.
- **E4 — Los tres L1 que escriben.** Antes de activar el bloqueo se decide uno por uno, igual que en #1529: subir el nivel (si el procedimiento necesita escribir) o sacar la escritura del agente (que la haga quien lo invoca). La decisión es de la operadora y queda en la PR; la línea base de excesos no se reabre.
- **E5 — Arreglo del clasificador de solo lectura de la sesión.** El modo `read-only` de esta spec pasa a usar el mismo clasificador de E2. Entrada ilegible en `read-only` pasa a bloquear; en `full` nada cambia.
- **E6 — Port TS con la misma entrada.** Un guard en `.opencode/plugins/guards/` con la misma lista y el mismo cierre, en `BEFORE_GUARDS`. La paridad se prueba con el corpus de `guard-corpus-cli.ts` (SE-510 AC-7), que hoy no lleva el agente: se añade un campo `agent` a cada caso. Precedente de divergencia: dos huecos que solo existían en TS (PRs #1237 y #1238).
- **E7 — TDD cruzado.** Pieza de autoridad: los tests los escriben Claude y Codex por separado, sin ver los del otro, y se suman; el código tiene que pasar los dos juegos. Las pruebas de inyección comprueban que no aparece un fichero testigo, no solo el código de salida.
- **E8 — Modo auditoría primero.** El guard sale registrando lo que habría bloqueado en `output/agent-runs/l1-guard.jsonl` (agente, herramienta, programa, veredicto; sin argumentos). Pasa a bloqueante con la revisión de la PR y una semana de registro delante.

### Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Medición E1 en los dos frontends y recuento de lo que habría bloqueado E2 en los transcripts de la última semana (solo lectura) | 1 |
| S1 | E2, E3 y E5 en bash, en modo auditoría (E8), con los tests de E7 | 3 |
| S2 | E4 resuelto, port TS (E6) y paso a bloqueante | 3 |

### Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-L1 | S0 deja en la PR la entrada real de PreToolUse de un subagente en cada frontend (campos, no valores) y la decisión de E1 | S0 |
| AC-L2 | **Negativo:** desde un L1, `git log -1; git push origin x` bloquea (hoy el modo de sesión lo deja pasar) | S1 |
| AC-L3 | **Negativo:** desde un L1, `touch f`, `echo x > f`, `find . -delete`, `rg --pre sh x`, `cat $(touch f)` bloquean y el fichero testigo no aparece | S1 |
| AC-L4 | Desde un L1, `git diff main...HEAD \| wc -l` y `rg -n foo src` pasan | S1 |
| AC-L5 | **Negativo:** cabecera del agente ilegible, agente desconocido o error interno del guard: bloqueo, no salida 0 | S1 |
| AC-L6 | Desde un agente L3 o desde la conversación principal, el guard no cambia ningún veredicto (regresión cero) | S1 |
| AC-L7 | azure-devops-operator: `curl -s -u … https://dev.azure.com/<org>/…` pasa; **negativo:** con `-X PATCH`, `-d`, `-o fichero` u otro host, bloquea | S1 |
| AC-L8 | **Negativo:** `SAVIA_PERMISSION_MODE=read-only` con `git log -1; git push` bloquea; con JSON inválido bloquea. Con `full`, la suite actual sigue verde | S1 |
| AC-L9 | Los tests de Claude y los de Codex están en el repositorio por separado y el guard pasa los dos | S1, S2 |
| AC-L10 | El corpus con campo `agent` da el mismo veredicto en bash y TS en todos los casos de AC-L2 a AC-L7 | S2 |
| AC-L11 | Los tres agentes de E4 tienen nivel o procedimiento cambiado y `validate-agent-permissions.sh` sigue en verde | S2 |

### Riesgos

- **Romper flujos que hoy funcionan** (E4 y órdenes legítimas fuera de la lista). *Mitigación:* S0 cuenta y E8 registra antes de bloquear.
- **Que el campo del agente no exista o cambie de nombre** entre versiones de Claude Code. *Mitigación:* E1 lo mide; un cambio de versión reejecuta S0, y sin campo el guard no se instala en ese frontend (no adivina).
- **Lista blanca demasiado corta** para jueces que usan `python3 -c` o `awk`. Se añaden con test, nunca por patrón abierto; `python3 -c` no entra (ejecuta código arbitrario).
- **Autoridad congelada.** Ver arriba; la operadora decide.

## Enmienda 2026-12-25: en solo lectura solo pasan consultas conocidas

**Motivo de la versión:** decisión humana — la operadora decidió el 2026-12-25, en pregunta interactiva: «Lista corta permitida».

Sustituye, para `Bash`, al enfoque de lista de órdenes prohibidas del §Diseño y a su «whitelist read-safe» (incluido `git fetch`, que escribe referencias y deja de pasar). Dos revisiones seguidas encontraron formas nuevas de colar un cambio en una lista de prohibidas. El modo `full` no cambia.

### Regla

`scripts/lib/readonly_command_judge.py` bloquea por defecto. Una línea pasa solo si **cada** orden que contiene está en la lista, con opciones conocidas como de consulta.

- **Gramática admitida:** palabras literales, comillas simples y dobles, `$HOME`, `$PWD`, `;`, saltos de línea, `&&`, `||`, `|`, paréntesis de agrupación, comentarios, redirecciones a `/dev/null` o entre descriptores, entrada con `<` y `<<<`.
- **Argumentos:** `uniq`, `date`, `git reflog` y el valor de `git -C` no admiten comodines ni `$HOME`/`$PWD` sin comillas, porque la expansión cambia cuántos argumentos hay. `tree` solo admite `-L`, `-I` y `-P` sueltas (`-L` también con dígitos).
- **Descriptores:** solo de una a tres cifras ASCII, también tras `>&` y `<&`. Un número más largo, o con otras cifras, pegado a una redirección bloquea. Delante de `&>` no hay descriptor: el número se juzga como argumento.
- **Bloquea siempre:** `((` (bash lo lee como aritmética y ejecuta las sustituciones entre comillas simples; la agrupación se escribe `( (`), sustituciones, otras variables y asignaciones, `$'…'`, llaves (salvo `@{…}`), heredocs, `eval`, `source`, funciones, alias, estructuras de control, `&`, envoltorios (`sudo`, `env`, `timeout`, `xargs`, `time`, `command`…), intérpretes con código o con guion, rutas en el nombre de la orden, redirección a fichero, entrada vacía o que no se puede trocear.

### Qué pasa

El juez es el único que decide sobre `Bash`: la tabla es lo que admite el hook. El hook solo deja pasar la orden si el juez sale con 0 y escribe exactamente el testigo `CONSULTA` (los saltos de línea finales no cuentan). Si el juez falta, falla, sale con un código que no conoce, sale con 0 sin el testigo (fichero vacío o cortado) o no responde en 4 s, el hook bloquea.

Aparte de `Bash`, el hook bloquea por nombre `Write`, `Edit`, `MultiEdit`, `NotebookEdit`, `apply_patch`, `create_file` y `modify_file`.

| Grupo | Órdenes | Opciones |
|---|---|---|
| Ficheros y texto | `ls cat head tail wc grep egrep fgrep cut tr nl paste comm rev tac column diff cmp stat du df basename dirname realpath readlink pwd cd echo sleep true false : which type jq whoami id uname ps sha256sum sha1sum md5sum od` | cualquiera (ninguna escribe ni ejecuta) |
| Con lista de opciones | `sort rg tree file date uniq` | solo las de consulta; `uniq` con un fichero; `date` sin argumento suelto |
| Listado | `find`, `test`, `[` | solo predicados u operadores de la lista |
| Imprimir líneas | `sed -n 'N,Mp' fichero` | ninguna otra forma |
| git | `status log diff show rev-parse rev-list ls-files ls-tree blame describe merge-base cat-file for-each-ref show-ref check-ignore shortlog grep reflog version`; `stash list/show`, `worktree list`; `branch` y `tag` en listado; `remote`, `remote -v/get-url/show`; `config --get*/--list` | solo las de consulta; delante solo `-C`, `--no-pager`, `-P`, `--no-optional-locks` |
| gh | `pr view/list/diff/checks/status`, `issue view/list/status`, `run list/view`, `release list/view`, `workflow list/view`, `repo view/list`, `label list`, `search prs/issues/repos/code/commits`, `auth status` | solo las de consulta; nunca `--web` ni `--show-token` |
| Versión | `python3 python node npm bash bats jq git gh rg` con `--version` | |

### Añadir una consulta

Una entrada en el juez, su caso que pasa y sus casos negativos en `tests/test-se354-solo-lectura-por-orden.bats`, y PR con revisión humana. No hay variable de entorno ni configuración que amplíe la lista. Antes de añadir una orden se comprueba que ninguna opción admitida escribe ficheros ni ejecuta programas.

### Criterios de aceptación añadidos

- **AC-6** Una orden u opción que no está en la lista bloquea (exit 2), también dentro de una línea compuesta.
- **AC-7** Lo que no se puede trocear con certeza bloquea, con el motivo y la alternativa en el mensaje.
- **AC-8** El análisis de líneas de varios MB crece de forma lineal.

### Límites

- **No hay segunda barrera.** Un hueco del juez es un hueco del modo. El testigo cubre un juez vacío o cortado por accidente, no uno sustituido a propósito: quien pueda reescribir el juez puede escribir el testigo.
- **No es un aislamiento.** Juzga el texto de la orden; no ejecuta ni vigila procesos.
- **La configuración ya existente manda.** Alias y funciones del perfil de shell, `PATH`, variables de entorno y la configuración de git, gh o rg de la máquina o del repositorio consultado pueden hacer que una consulta de la lista ejecute un programa. La sesión no puede crearlas desde `Bash`, pero no se comprueban. No usar este modo como defensa frente a un repositorio no fiable.
- `git status` puede refrescar el índice; las consultas de `gh` y `git remote show` usan la red.
- Solo cubre lo que el registro de hooks le envía. El matcher de `.claude/settings.json` es `Edit|Write|Bash`, de nombres exactos: en una sesión de Claude Code, **`NotebookEdit` no llega al hook y no se bloquea** (tampoco `MultiEdit`) hasta que se amplíe ese registro. Otras herramientas (MCP, p. ej.) quedan fuera, y OpenCode no tiene port (ver la enmienda PROPOSED de arriba, E6).
- Se bloquean consultas legítimas habituales: `git fetch`, `gh api`, scripts del repositorio (`bash scripts/…`), `awk`, `curl`, `for`/`if` y cualquier orden con `$(…)` o variables propias.
