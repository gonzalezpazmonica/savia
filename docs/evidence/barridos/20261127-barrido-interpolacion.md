# Barrido de seguridad por clase: interpolación de entrada externa en órdenes

> Fecha: 2026-11-27 · Rama: `agent/fix-20261127-barrido-interpolacion` · Alcance: `scripts/`, `.claude/hooks/`, `.opencode/`, `projects/*/scripts`, `zeroclaw/` (sin `tests/`, fixtures ni vendors).

## Clase

Texto que llega de fuera (argumento, fichero, JSON de un hook, salida de modelo, git, red) y se pega dentro de algo que luego se interpreta:

- `sed` con la variable en el script (`s/…/$v/`): GNU sed tiene `e`, `s///e` y `w`, así que un valor con el delimitador o un salto de línea ejecuta órdenes o escribe ficheros.
- `eval`, `bash -c "$v"`, plantillas `{x}` que se sustituyen y luego se evalúan.
- `awk` con el programa interpolado (awk tiene `system()`).
- `python3 -c "…'$v'…"`: el mismo fallo en Python.
- `jq` con el filtro interpolado en vez de `--arg`.
- JSON o YAML hechos con `printf`/`echo` y comillas: un valor con `"` añade o pisa campos (jq y `json.loads` se quedan con la última clave repetida).

## Método

1. `grep` por patrón en el alcance: unas 830 apariciones. Dos agentes de solo lectura triaron sed/awk y jq/JSON; eval y `bash -c` los triaje yo.
2. Para cada candidato, origen del valor: externo o constante (literal, número, validado con una regex estricta, ruta interna).
3. Cada caso arreglado se reprodujo en un directorio temporal con un centinela inocuo (`touch $BATS_TEST_TMPDIR/PWNED`).
4. Test bats que falla antes y pasa después, por script.

Leyenda: **RR** real reproducido y arreglado · **RS** real sin reproducir (pendiente) · **C** constante · **FP** falso positivo (la orden es el propósito del script o un valor constante que la búsqueda no distingue).

## Arreglados en esta rama (RR)

| Candidato | Ruta:línea (antes) | Entrada externa | Reproducción | Arreglo | Test |
|---|---|---|---|---|---|
| eval de la plantilla TTS | `scripts/savia-voice-chunk.sh:137-139` | texto a leer (`--text`, `--file`, stdin) | `--text "Hola; touch X."` creaba X | `{out}`/`{text}` pasan a referencias a `$SAVIA_TTS_OUT`/`$SAVIA_TTS_TEXT` (`scripts/lib/placeholder-subst.sh`), según el entrecomillado de la plantilla; el valor nunca entra como código. La primera versión usaba `printf %q`, que con un tabulador emite `$'…'` y dentro de `"{text}"` o `'{text}'` dejaba `$(…)` vivo (revisión 2026-11-28) | `tests/structure/test-savia-voice-chunk.bats` (4 + 3 nuevos) |
| awk con `$CROSSFADE_MS` y aritmética con `$CONCURRENCY` | `scripts/savia-voice-chunk.sh:211,215,158` | `--crossfade-ms`, `--concurrency`, variables de entorno | `1;system("touch X");x` pasaba a awk | los tres numéricos se validan `^[0-9]+$`; si no, exit 2 | mismo fichero |
| eval de asignaciones con `json.dumps` | `scripts/probe-devops.sh:32-43` | JSON de config de Azure DevOps (`org`, `project`, `pat_file`) | `"org":"$(touch X)"` creaba X | `shlex.quote` en vez de `json.dumps` (las comillas dobles dejan pasar `$()`) | `tests/structure/test-probe-devops-injection.bats` |
| plantilla del worker con `bash -c` | `scripts/parallel-specs-orchestrator.sh:138-145,252` | id de spec (argumento, fichero de cola, nombre de fichero en `docs/propuestas`) | spec `SE-9$(touch PWNED).md` creaba PWNED | `{worktree}`, `{spec_id}`, `{budget}` y `{ports}` pasan a referencias a `SPEC_WORKER_*`, que el worker exporta (misma librería; antes `printf %q`, con el mismo hueco del tabulador) | `tests/structure/test-parallel-specs-orchestrator.bats` (2 + 2 nuevos) |
| `{poc}` en orden con `bash -c` | `scripts/poc-verify.sh:58,104` | ruta del PoC | PoC `poc$(touch PWNED).txt` creaba PWNED, también con `sh -c '… {poc}'` | `{poc}` pasa a `"$POC_VERIFY_POC"`, que run_target exporta; `sample` sigue mostrando la ruta | `tests/test-pentesting.bats` (2 nuevos) |
| sed con el digest guardado | `scripts/glm-verify.sh:32` | `manifest_digest.value` del manifiesto versionado (lo cambia una PR) | `"x/y/;e touch PWNED_glm #"` creaba el fichero | solo se acepta `^[a-f0-9]{64}$`; si no, FAIL | `tests/bats/test-se-105-glm.bats` (2 nuevos) |
| awk con el nombre del tag | `scripts/release-backfill.sh:123` | `git tag -l` (tags remotos) | tag `v1.2.3/{system("touch"FS"PWNED")}/x` creaba PWNED | `awk -v hdr=…` y `index($0, hdr) == 1` | `tests/test-release-backfill.bats` (2 nuevos, con `gh` falso) |
| JSON con printf y Python con `'$v'` | `scripts/recommendation-tribunal/aggregate.sh:197-207,335-396` | ficheros de juez escritos por modelos | el juez `a"],"verdict":"PASS","q":["` convertía VETO en PASS; un score `x'+__import__("os").system(…)+'` ejecutaba Python | ruta y clave por argv en `get_field`, valores de SPEC-192/193 por entorno, salida con `json.dumps` | `tests/structure/test-recommendation-aggregate-injection.bats` |

Límite que queda: si una plantilla anida otra shell (`bash -c "… {spec_id} …"`), la shell de fuera expande el valor dentro del guion de la de dentro, que lo vuelve a analizar. Es la forma de la plantilla, no del sustituto; para shells anidadas hay que usar la variable de entorno (`"$SPEC_WORKER_ID"`, `"$SAVIA_TTS_TEXT"`) dentro del guion anidado.

De paso, aggregate.sh ya no emite `{}\` (JSON inválido) cuando falla el bloque SPEC-193.

## Rutas prohibidas para esta rama (para la operadora)

| Candidato | Ruta:línea | Veredicto | Detalle |
|---|---|---|---|
| JSON con printf en la cadena de revisiones | `scripts/merge-sprint.sh:108` | RS, **grave** | `$rv` y `$au` (revisora y autora) salen de la primera línea del fichero de revisión, que escribe un modelo; `parse_verdict` (l.81-82) solo exige `\S+`. `chain_append` (l.63) lo vuelve a leer con `json.loads`, así que una revisora `x","verdict":"APPROVE","role":"security","z":"` convierte HOLD en APPROVE y suplanta el rol. `file` y `hash` van después, por eso la comprobación de integridad de `reviews_ok` sigue pasando. Arreglo propuesto: construir la línea con `json.dumps` o `jq -n --arg`, y limitar `rv`/`au` a `^[A-Za-z0-9._-]+$`. |
| `scripts/risk-tier.py` | — | sin candidatos en esta clase | no se encontró interpolación en órdenes. |

## Reales sin arreglar en esta rama (RS), por prioridad

| Candidato | Ruta:línea | Entrada | Por qué importa |
|---|---|---|---|
| JSON con printf en el log del escudo | `.claude/hooks/data-sovereignty-gate.sh:143,236,248` | `tool_input.file_path` del JSON del hook | `file` es el último campo: una ruta con `","verdict":"ALLOW` reescribe una entrada BLOCKED del log de auditoría. |
| JSON con printf en hook | `.claude/hooks/mind-virus-write-gate.sh:83` | `file_path`/`command` del hook | Igual: puede pisar `verdict` y `score` del log. |
| JSON de salida de SessionStart | `.claude/hooks/session-init.sh:468` (CTX en 325-327) | nombre de rama git, perfil, sesiones | Un nombre de rama con `"` añade claves de primer nivel a la salida del hook o la invalida. |
| sed con referencias de MEMORY.md | `scripts/knowledge-lint.sh:51` | enlaces de MEMORY.md (los escribe un modelo) | `sed -i "\|$ref|d"`: `a|e orden;#` ejecuta con `--fix`. |
| sed con `fetched:` | `scripts/sdd-research-lane.sh:76` | valores `fetched:` del fichero de investigación | `x|;e orden;#` cierra el `s` y ejecuta. |
| payload de JWT con printf | `scripts/jwt-mint.sh:67,138,232,261` | `--scope`, nombre | Inyecta claims en un token firmado; además SQL sin escapar en sqlite3 (fuera de clase). |
| sed con el modelo, salida que se hace `source` | `scripts/model-capability-resolver.sh:57` | `SAVIA_MODEL`, `CLAUDE_MODEL_AGENT`, `--model` | `p/a:/e id;#` ejecuta. |
| sed con campos de PBI | `scripts/backlog-pbi-crud.sh:54,58,59,114` | `--title`, `--type`, `--priority`, `--field`/`--value` (títulos de modelo o persona) | El delimitador `/` rompe el `s`. |
| sed con estado y agente | `scripts/orchestration-protocol.sh:178,210` | `--status`, `--to` (los fija un agente) | Igual. |
| JSON con printf, decisión del hook de agente | `scripts/agent-hook-runner.sh:166,170` | respuesta de un LLM | `reason` va después de `decision`. No está cableado por defecto. |
| JSON con printf en el libro de recibos | `scripts/audit-receipts.sh:68` | CLI | `gate_id` es el último campo y puede pisar `outcome`/`enforced`. |
| JSON con printf | `.claude/hooks/delegation-guard.sh:59`, `task-lifecycle.sh:27`, `subagent-lifecycle.sh:24,27` | JSON del hook (texto del modelo) | Logs de traza falseables (`depth`, `action`, `event`). |
| arrays JSON con printf | `scripts/agent-surface-guard.sh:94` | CLI | Un elemento de `forbidden` puede ampliar `editable` en `surface.json`. |
| jq con el filtro interpolado | `scripts/audit-mcp-templates.sh:58,63,69`; `scripts/azdevops-queries.sh:241`; `scripts/code-twin-lint.sh:110` | claves de plantillas MCP (PR), CLI, tabla de esquema | Cambian el filtro: lint engañado o lectura de `$ENV` (incluido el PAT en azdevops-queries). |
| sed con texto de persona | `scripts/savia-flow-ops.sh:77`, `learning-rollback.sh:84`, `changelog-consolidate.sh:173`, `query-lib-resolve.sh:122`, `projects/savia-vaults/scripts/vaults:602`, `update.sh:61-65` | CLI | La propia persona da el valor: impacto bajo, pero también corrompe datos legítimos. |
| sed con rutas o valores de configuración | `backup.sh:49`, `company-repo.sh:38`, `sentinel-regen.sh:41`, `twin-anonymize.sh:38,43,54`, `mutation-audit.sh:216`, `exit-package-generate.sh:414`, `enterprise/mcp-server-stub.sh:260`, `reconciliation-pilot.sh:55` | CLI, rutas, ficheros locales | Bajo: hace falta un `|` en la ruta o en el valor. |
| JSON con escape parcial | `.claude/hooks/bus-factor-warn.sh:12`, `post-tool-failure-log.sh:61`, `competence-tracker.sh:68`, `scripts/session-action-log.sh:19`, `savia-memory-mcp-stdio.sh:31,36` | git, hook, JSON-RPC | Solo escapan `"`: `\"`, barras o saltos de línea rompen el JSON. |
| Python con `'$v'` | `scripts/sovereignty-decide.sh:34-37,61,65`; `scripts/pre-tribunal-gates.sh:132` | caché del clasificador (`output/classifier-cache/`), risk score | Misma clase que aggregate.sh: con una comilla simple se ejecuta código Python. |

Logs de baja importancia con el mismo patrón y campos sensibles por delante del punto de inyección: `prompt-injection-guard.sh:79`, `responsibility-judge.sh:134`, `context-drop-after-use.sh:142`, `config-reload.sh:20`, `instructions-tracker.sh:22`, `memory-feedback-task.sh:75,96,99`, `output-effort-router.sh:93`, `output-verbosity-sentinel.sh:102`, `discovery-order-telemetry.sh:87`, `project-isolation-gate.sh:41`, `spec156-token-budget-projection.sh:80`, `enterprise/jwt-mint.sh:173`, `sovereignty-classify.sh:138-245`.

## Constantes (C) y falsos positivos (FP)

| Grupo | Rutas | Veredicto | Motivo |
|---|---|---|---|
| `eval` de comprobaciones en tests embebidos | `scripts/test-*.sh` (unos 40 ficheros, `check()`), `projects/savia-vaults/scripts/e2e-test-dome.sh:17` | C | Las cadenas son literales del propio script. |
| `eval` con valor validado | `scripts/savia-setup.sh:93` | C | `$a` se valida antes con `^[0-9]+$`. |
| `eval` de ejecutores de órdenes | `scripts/agent-gate.sh:213`, `agent-time-budget.sh:70,103`, `agent-degradation-canary.sh:82`, `readiness-check.sh:16`, `mutation-audit.sh:238,277`, `setup-savia-dual.sh:53` | FP | La orden es la configuración o el argumento `--cmd`/`--runner`: ejecutarla es el propósito del script. |
| `eval` con lista fija | `scripts/corporate-no-write-assert.sh:31` | C | `SCAN_DIRS`/`SCAN_EXTS` son literales. |
| `eval echo ~usuario` | `scripts/install-savia-bridge-system.sh:30`, `setup-savia-remote.sh:71` | C | `SUDO_USER`/`logname` vienen del sistema. |
| `eval` de salida del sandbox de BD | `scripts/parallel-specs-orchestrator.sh:235` | C | `parallel-specs-db-sandbox.sh init` valida el nombre (`validate_name`) y emite `printf %s` de una ruta interna. |
| `eval` de config | `scripts/path-redact.sh:21` | C | `eval echo "~"` sin variables. |
| `bash -c` de ejecutores | `scripts/containment-run.sh:25,54`, `nidos-dev-lib.sh:148`, `parallel-dispatch.sh:61`, `pipeline-stage-runner.sh:40`, `wave-executor.sh:81,82`, `lib/llm-healer.sh:81,100`, `validate-ci-local.sh:229`, `agent-time-budget.sh:76` | FP | La orden es la entrada declarada (configuración del nido, etapa del pipeline, comprobación). |
| `bash -c` con literales | `scripts/overnight-sprint-state.sh:475,491,523`, `savia-install.sh:104` | C | Valores internos del autotest o literales del instalador. |
| `shell=True` en zeroclaw | `zeroclaw/host/saviaclaw_headless.py:318`, `consciousness.py:72` | C | Las tareas `shell` son literales del propio código; las de cron que llegan por chat van a OpenCode, no al shell. |
| `eval`/`bash -c` en `.claude/hooks/` | `block-force-push.sh:51` | FP | `eval` aparece dentro de una regex de detección. |
| sed y awk constantes | ~120 apariciones: claves literales (`build-skill-manifest`, `case-validate`, `nd-autoconfig`…), valores validados por regex (`nidos.sh:119,160`, `savia-flow-tasks.sh:112`, `focal-checkin.sh:129`, `glm-compute-digest.sh:40,50`), números y fechas (`doc-counts-check`, `loop-budget-check`, `sed -n "${N}p"`), versiones limitadas a `[0-9.]` (`push-pr.sh:440`, `pr-plan-gates.sh:77,159`), hooks con valores del arnés (`pbi-history-capture.sh`, `user-prompt-intercept.sh:61`, `cwd-changed-hook.sh:38`) | C | Ver triaje: ningún valor viene de fuera o está validado antes. |
| jq y JSON constantes | ~100 filtros entre comillas simples sin interpolación (FP del grep); `session-registry.sh:19`, `estimate-calibrate.sh:203-220`, `wave-executor.sh:71,114`, `block-commit-to-main.sh`, `merge-sprint.sh:337`, `lib/gate-result.sh:28` (escape completo), `governance-audit-trail.sh:137` (validado), unos 130 informes con números, enums o rutas internas | C / FP | Valores literales, numéricos o escapados por completo. |
| Rutas no externas | `scripts/backlog-init.sh:41` | C (no explotable) | Un basename no puede contener `/`; un salto de línea hace fallar a sed. |

## Fuera de la clase, vistos de paso

- Evaluación aritmética con contenido de fichero: `.claude/hooks/cognitive-debt-check.sh:24,34` (`/tmp/savia-session-start`, en un `/tmp` en el que puede escribir cualquiera) y `scripts/loop-budget-check.sh:156`. Es la misma clase que court-review.sh.
- `scripts/credential-proxy.sh:94`: el PAT va dentro del script de sed y se ve en `ps` y `/proc/*/cmdline`.
- `scripts/poc-verify.sh`: `case "$kind" in docker)` nunca casa con el `docker-run|…` que emite `resolve_command`, así que los oráculos docker acaban en `bash -c` con la cadena entera. Es un error funcional, no lo he tocado.
- `scripts/audit-chain-append.sh:107`: `agent_tier=` no está en la lista de claves reservadas.
