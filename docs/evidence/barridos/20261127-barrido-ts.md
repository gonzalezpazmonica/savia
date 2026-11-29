# Barrido de seguridad TS/JS: 2026-11-27

Alcance: `.opencode/plugins`, `scripts/opencode-plugin/savia-gates`, `projects/*/src` (savia-vaults, soul-continuity, savia-web, savia-monitor, savia-sonora), `.claude/hooks` y `zeroclaw/`. No hay TS/JS en `.claude/hooks` ni en `zeroclaw/`. Quedan fuera los tests, fixtures, `node_modules` y `dist`.

Clases buscadas:

- `child_process` con `shell: true` o `exec`/`execSync` con una cadena.
- `new RegExp` con entrada externa sin escapar (ReDoS o patrón inválido).
- `path.join`/`resolve` con entrada externa sin contención.
- `JSON.parse` sin `try` en hooks que deberían fallar cerrado.

Los casos se reproducen con un centinela inocuo: crear un fichero en el directorio temporal del test. Test: `tests/test-barrido-ts-inyeccion.bats`. Antes del arreglo pasaba 1 de 6; después pasan 6 de 6.

## Tabla

| Candidato | Clasificación | Ruta:línea (antes del arreglo) | Nota |
|---|---|---|---|
| `BackupManager.create`: `execSync` de tar con la ruta entre comillas dobles | **real reproducido** (arreglado) | `projects/savia-vaults/src/backup/index.ts:31` | `savia-vaults backup create -p 'x$(touch PWNED)'` (o un cwd con ese nombre) ejecutaba la orden. Ahora usa `execFileSync('tar', […, '--', base])` |
| `BackupManager.restore`: `execSync` de tar con `--target` | **real reproducido** (arreglado) | `projects/savia-vaults/src/backup/index.ts:111` | `--target 'out$(touch PWNED)'` ejecutaba. Ahora usa `execFileSync` |
| `BackupManager.restore`: id dentro de la orden | real sin reproducir | `projects/savia-vaults/src/backup/index.ts:102-111` | Antes hay un `existsSync` sobre `path.join(backupsDir, id)`, así que un id con `$(…)` solo llega a la orden si ese fichero existe. El test de regresión pasa antes y después. Queda cubierto por `execFileSync` |
| `syncToNextcloud`: `execSync` de curl con usuario y URL de variables de entorno | real sin reproducir (arreglado) | `projects/savia-vaults/src/backup/index.ts:70` | La entrada viene de `NEXTCLOUD_URL`/`NEXTCLOUD_USER` (configuración local). Además la credencial en base64 quedaba en argv, visible con `ps`. Ahora va `execFileSync('curl', …)` con `-H @fichero` (0600, temporal) y la URL con `encodeURIComponent` |
| `block-proposal-as-source` (SE-235): `execSync` de `git log`/`git branch` con la ruta sacada del contenido que escribe el modelo | **real reproducido** (arreglado) | `.opencode/plugins/guards/block-proposal-as-source.ts:86,93` | Con `content: "source: $(touch${IFS}X)"` en una rama que no es `agent/*`, la orden se ejecutaba. El guard no está registrado en `savia-foundation.ts` (solo lo usa su test): hoy no hay explotación en vivo, pero sí al cablearlo. Ahora git va sin shell. **Bug funcional de paso**: el segundo `git log` no llevaba `--all`, así que `--contains` recibía un vacío y el guard nunca detectaba un fichero que solo está en `agent/*`. Corregido y con test. Revisión 2026-11-28: el `--all` sobre el último commit daba falso positivo con un fichero de main modificado luego en `agent/x`; ahora decide por existencia de la ruta en el árbol de cada rama (`for-each-ref` + `ls-tree`), con test del caso negativo |
| `tdd-gate`: `new RegExp(\`\\.${ext}$\`)` con la extensión de la ruta | real reproducido, impacto bajo (arreglado) | `.opencode/plugins/guards/tdd-gate.ts:56` | `src/a.ts(` lanzaba `SyntaxError`. El before-guard lanza, así que la herramienta queda bloqueada (falla cerrado, con falso bloqueo). No se consiguió ReDoS: el texto probado es el propio patrón, sin repeticiones largas. Ahora usa `endsWith`/`slice` |
| `block-proposal-as-source`: `new RegExp(pattern.source)` | constante | `.opencode/plugins/guards/block-proposal-as-source.ts:48` | Clona patrones fijos |
| `sycophancy-guard`: patrones de `scripts/anti-adulation/regex-patterns.json` | constante | `.opencode/plugins/guards/sycophancy-guard.ts:42` | Fichero del repo; falla cerrado si es inválido |
| `block-force-push`, `block-infra-destructive`, `leakage-patterns`, `dome-guard` (`TOKEN_SPLIT`…) | constante | `.opencode/plugins/guards/block-force-push.ts:47,60,88-96`; `block-infra-destructive.ts:20`; `lib/leakage-patterns.ts:15-39`; `savia-gates/lib/dome-guard.ts:356-358` | Construidos con literales |
| `shell-bridge`: `matcherExpression(matcher)` | constante (configuración) | `scripts/opencode-plugin/savia-gates/lib/shell-bridge.ts:241` | El matcher viene de `settings.json` del repo; los globs se escapan |
| `shell-targets`: `globRegex(pattern)` | fuera de alcance | `scripts/opencode-plugin/savia-gates/lib/shell-targets.ts:708` | Arreglado en otra rama (según el encargo) |
| `shell-bridge`: `["bash","-c",h.command]` | constante (configuración) | `scripts/opencode-plugin/savia-gates/lib/shell-bridge.ts:348` | Ejecuta el `command` de un hook declarado en `settings.json`; es su función |
| `trusted-guards`: `bwrap … bash -c command` | falso positivo | `scripts/opencode-plugin/savia-gates/lib/trusted-guards.ts:228` | Es la orden que el agente pidió ejecutar, metida en el sandbox; es su función |
| `block-proposal-as-source`: `git branch --show-current` | constante | `.opencode/plugins/guards/block-proposal-as-source.ts:73` | Sin entrada; también pasa a `execFileSync` |
| `savia-vaults files/setup.ts`: `spawn('/bin/sh', ['-c', '"$0" "$1" … "$2"', …])` | falso positivo | `projects/savia-vaults/src/files/setup.ts:435` | Valores como parámetros posicionales entre comillas, no interpolados |
| `savia-vaults schema/registry.ts`: `new RegExp(propDef.pattern)` | constante (configuración) | `projects/savia-vaults/src/schema/registry.ts:92` | Patrón de los YAML de `schemaDir`. Observación: un patrón inválido se ignora con `catch {}` (falla abierto en la validación); no es de esta clase |
| `savia-vaults compliance/transparency.ts`: `new RegExp(field)` | constante | `projects/savia-vaults/src/compliance/transparency.ts:130` | `field` siempre literal (`ai_system`…) |
| `savia-vaults search/identifiers.ts` | falso positivo | `projects/savia-vaults/src/search/identifiers.ts:18` | Escapa `esc` antes |
| `soul-continuity web/receta/patrones.ts` | falso positivo | `projects/soul-continuity/src/web/receta/patrones.ts:27` | Escapa los metacaracteres de cada trozo |
| `soul-continuity api/schema.ts`: `new RegExp(s.pattern)` | constante | `projects/soul-continuity/src/api/schema.ts:47` | Patrones del esquema del propio proyecto |
| `soul-continuity grabacion.ts`, `oauth.ts` | constante | `projects/soul-continuity/src/web/adaptador/grabacion.ts:31-32`; `src/adapters/oauth.ts:126` | Listas literales |
| `savia-vaults storage/index.ts`: read/write/delete | falso positivo | `projects/savia-vaults/src/storage/index.ts:52,72,112` | `security.contain(requested)` antes de tocar disco |
| `savia-vaults retrieval/guard.ts`: `path.join(d.path, rel)` | falso positivo | `projects/savia-vaults/src/retrieval/guard.ts:110` | `safeRelPath` + `realpath` + `startsWith(root+sep)` + `O_NOFOLLOW` |
| `savia-vaults files/{store,ledger,uploads}.ts`: `path.join(dir, id)` | falso positivo | `files/store.ts:450,963`; `files/ledger.ts:104-105`; `files/uploads.ts:44-45,74` | Ids validados con `DOCUMENT_RE`/`UPLOAD_ID_RE`/`re.test(id)` |
| `savia-vaults search/index.ts`: `readRaw(relPath)` | constante | `projects/savia-vaults/src/search/index.ts:215,224` | `relPath` sale del índice propio, no de la petición |
| `soul-continuity activacion.ts`: `rutaRecibo(dir,id)` | falso positivo | `projects/soul-continuity/src/web/adaptador/activacion.ts:38-41` | `^[a-z0-9-]+$` antes del join |
| `soul-continuity credentials/store.ts`: PowerShell | falso positivo | `projects/soul-continuity/src/credentials/store.ts:193-214` | Script fijo `-EncodedCommand`, datos por stdin, ruta absoluta de `SystemRoot` validada |
| `JSON.parse` en guards de OpenCode y savia-gates | falso positivo | `.opencode/plugins/guards/{subagent-audience-filter.ts:50,dispatch-trace.ts:73,context-drop-after-use.ts:77,learning-recall-guard.ts:78,sycophancy-guard.ts:33}`; `savia-gates/lib/{dome-guard.ts:1403,1617,shell-bridge.ts:137,269,529,539,705,mcp-effect-guard.ts:127,230}` | Todos dentro de `try` |
| `data-sovereignty-gate`: `JSON.parse` de la salida del clasificador | constante (decisión de diseño, para la operadora) | `.opencode/plugins/guards/data-sovereignty-gate.ts:169-193` | Va en `try`, pero una salida malformada se trata como ALLOW (comentado: «regex already ran»). Es falla abierta deliberada; no lo cambio sin spec |

## Rutas reservadas

`scripts/merge-sprint.sh` (bash) y `scripts/risk-tier.py` (Python) no tienen código TS/JS y quedan fuera de esta clase. No los he tocado ni revisado aquí.

## Límites

- No he leído entero cada `path.join` de savia-vaults y soul-continuity (unos 60 sitios). He revisado los que reciben ids o rutas de la petición: MCP `vault_read/write`, retrieval, files y uploads. El resto opera sobre rutas de configuración o del índice propio.
- No he podido pasar la suite vitest de savia-vaults en el worktree (no hay `node_modules`); el cambio del backup lo ejecuta el test bats con bun. No hay tests vitest de `backup/`.
