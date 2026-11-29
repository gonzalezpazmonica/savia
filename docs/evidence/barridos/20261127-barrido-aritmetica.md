# Barrido por clase: evaluación aritmética de bash con entrada externa (2026-11-27)

> Rama `agent/fix-20261127-barrido-aritmetica`. Disparador: `scripts/court-review.sh score 'HOME[$(touch X)]'`
> ejecutaba la orden (lo arregla otra rama, `agent/fix-20261127-court-review-score`; aquí no se toca).

## La clase

Bash evalúa de forma recursiva el texto de una variable cuando esta entra en un contexto aritmético.
Si el valor es `HOME[$(orden)]`, evaluar el índice ejecuta la orden. Contextos afectados, comprobados
en este bash (5.x) con un centinela:

| Contexto | ¿Ejecuta? |
|---|---|
| `$(( x ))`, `(( x ))`, `let`, `declare -i x; x=$v` | sí |
| `[[ $x -lt 5 ]]` (y `-le -gt -ge -eq -ne`) | sí |
| índice de array indexado `arr[$x]` | sí |
| `[ "$x" -lt 5 ]` (builtin `test`) | no: «se esperaba un entero» |
| `$(( 10#$x ))` | no: error de base antes de evaluar |
| array asociativo `declare -A m; m[$x]` | no: la clave es texto |

Arreglo correcto: validar con `[[ $x =~ ^[0-9]{1,N}$ ]]` antes de la aritmética. Ojo: el `=~` dentro
de `[[ ]]` no evalúa aritmética; el `-lt` sí.

## Método

1. Escáner heurístico (fuera del repo) sobre `scripts/`, `.claude/hooks/`, `.opencode/`, `zeroclaw/`,
   `projects/*/scripts`, sin `fixtures`, `node_modules`, `vendor` ni `target/`. Busca variables en
   contextos aritméticos cuyo valor venga de argumento, `jq`/`yq`, `read`, `cat`/`head`/`tail`,
   `sed`/`awk`/`cut`, red, `git` o entorno, y descarta las que tienen una validación numérica visible.
   Resultado: **901 apariciones en 296 ficheros**.
2. Lectura a mano de todo lo que no es CLI ni entorno (hooks, fuentes `jq`/fichero/`git`, unos 110 casos)
   y de una muestra de los de argumento.
3. Reproducción con centinela (`touch $BATS_TEST_TMPDIR/pwned`) de cada caso real.

Modelo de amenaza aplicado:
- **Externo**: JSON de un hook, salida o fichero escrito por el modelo, ficheros de estado en `/tmp` o
  `$TMPDIR` (cualquier usuario local los puede plantar), red.
- **CLI de la operadora**: argumento escrito por una persona. Es real, pero quien lo escribe ya puede
  ejecutar órdenes; solo sube de gravedad si un agente o un hook construye el argumento.
- **Constante o de confianza**: entorno de la operadora (`${X:-N}`), salida de herramientas propias que
  solo emiten números (`wc -l`, `grep -c`, `jq length`, `grep -o '[0-9]+'`, `tr -dc 0-9`), ficheros del
  propio repo con la misma confianza que el código que los lee.

## Resultado

| Candidato | Ruta:línea | Origen del valor | Clasificación | Estado |
|---|---|---|---|---|
| `propuestas-index-refresh` lock | `.claude/hooks/propuestas-index-refresh.sh:50` | `/tmp/propuestas-index-refresh.lock` (ruta fija) | **real reproducido** | parche (ver abajo) |
| `cognitive-debt-check` inicio de sesión | `.claude/hooks/cognitive-debt-check.sh:36` | `/tmp/savia-session-start` por defecto | **real reproducido** (opt-in) | parche |
| `postponement-judge` contador | `.claude/hooks/postponement-judge.sh:40,141` | `/tmp/postponement-judge-<sesión>.count` | **real reproducido** | parche |
| `discovery-order-telemetry` estado | `.claude/hooks/discovery-order-telemetry.sh:71,78` | `${TMPDIR:-/tmp}/discovery-order-<sesión>.state` | **real reproducido** | parche |
| `confidence-calibrate report` `.confidence` | `scripts/confidence-calibrate.sh:34` | `data/confidence-log.jsonl`, lo escribe el modelo (confidence-protocol, paso 8.5) | **real reproducido** | arreglado |
| `contract-pin pin` `max_ver` | `scripts/contract-pin.sh:89` | `.version` de `config/contract-digests.json` o `CONTRACT_DIGESTS_FILE` | **real reproducido** | arreglado |
| `court-review score` | `scripts/court-review.sh:91` | argumento (veredicto de jueces) | real reproducido (hoy) | otra rama |
| `merge-sprint` `grant_field max_merges` | `scripts/merge-sprint.sh:713-714` | `grant.json` (lo escribe la operadora, 0600) | real sin reproducir | **para la operadora**, no tocado |
| `merge-sprint` `pr_tier` | `scripts/merge-sprint.sh:1201` | salida de `risk-tier.py` vía `json…get("tier",4)` | constante (código propio) | **para la operadora**, no tocado |
| `merge-sprint` resto (156, 244, 338, 532, 935, 1306) | `scripts/merge-sprint.sh` | Python en heredoc o `$#` | falso positivo | — |
| `scripts/risk-tier.py` | — | es Python, fuera de la clase | sin casos | — |
| `coherence-court score` | `scripts/coherence-court.sh:295` | argumento | falso positivo: `_require_uint` antes (l. 37-42) | — |
| `criticality-engine` / `criticality-scoring` | `scripts/criticality-engine.sh:66,185` | frontmatter de specs | falso positivo: `dim_value`, `sp_value`, `ymd_epoch` validan | — |
| `context-meter` | `scripts/context-meter.sh:76,102` | argumento / instantánea | falso positivo: `is_uint` + `10#` | — |
| `test-coverage-ratchet` | `scripts/test-coverage-ratchet.sh:51` | `sed` con `[0-9]+` + `10#` | falso positivo | — |
| `sycophancy-strip` | `.claude/hooks/sycophancy-strip.sh:127,149` | `jq` sobre la salida del detector propio | constante (código propio) | — |
| `memory-write-sanitize`, `context-sanitize-input` | `.claude/hooks/memory-write-sanitize.sh:124`, `.claude/hooks/context-sanitize-input.sh:138-168` | `.homoglyph_score` del escáner propio | constante | — |
| `context-greedy-inject` | `.claude/hooks/context-greedy-inject.sh:197` | `.tokens_full` del script propio | constante | — |
| `re-anchor-redlines` | `.claude/hooks/re-anchor-redlines.sh:66-109` | estado en `$STATE_DIR` leído con Python | constante (Python normaliza) | revisar si `STATE_DIR` cae en `/tmp` |
| `memory-auto-capture`, `live-progress-emitter` | `.claude/hooks/memory-auto-capture.sh:23`, `.claude/hooks/live-progress-emitter.sh:32` | fichero en `$HOME` | constante (solo la operadora escribe) | — |
| `spec156-token-budget-projection` | `.claude/hooks/spec156-token-budget-projection.sh:62,75` | `tr -dc '0-9'` | falso positivo | — |
| `emotional-regulation-monitor` | `.claude/hooks/emotional-regulation-monitor.sh:39-57` | `grep -oE '[0-9]+'` | falso positivo | — |
| `lib/gate-result.sh` baseline | `.claude/hooks/lib/gate-result.sh:91` | `config/gate-unknown-baseline.txt` del repo | constante (confianza del repo) | — |
| `verification-middleware` | `scripts/verification-middleware.sh:398,457` | JSON que genera el propio script | constante | — |
| `rca-eval-runner` | `scripts/rca-eval-runner.sh:163` | puntuación de `score_case` (Python propio) | constante | — |
| baselines de ratchet (`hook-test-coverage-audit:105`, `agent-size-audit:165`, `opencode-parity-audit:163`, `ci-extended-checks:145,183`, `baseline-tighten:78`, `hook-latency-audit:149`) | `scripts/…` | fichero del repo | constante (confianza del repo) | — |
| `loop-budget-check` racha CI | `scripts/loop-budget-check.sh:187` | `$LOOP_BUDGET_DIR/<skill>/.loop-ci-red-streak` | real sin reproducir si `LOOP_BUDGET_DIR` es compartido | pendiente |
| `audit-receipts` secuencia | `scripts/audit-receipts.sh:38` | `$LEDGER_DIR/.seq` | real sin reproducir si el ledger es compartido | pendiente |
| `skill-feedback-rank` | `scripts/skill-feedback-rank.sh:61` | `jq add` sobre un log (si `.total` es texto, `add` concatena) | real sin reproducir | pendiente |
| `jq … length` (`roadmap:72`, `wave-executor*`, `validate-devops-checks`, `guardrail-audit`, `agent-run-report`, `pr-plan-queue-check`, `eval-lint`) | `scripts/…` | `length` siempre es número | falso positivo | — |
| Contadores de herramientas (`wc`, `grep -c`, `git rev-list --count`, `nvidia-smi`, `df`, `/proc/meminfo`) | ~140 apariciones | salida numérica del sistema | constante | — |
| Variables de entorno `${X:-N}` | 107 apariciones | entorno de la operadora | constante (confianza) | — |
| Argumentos de CLI (`--limit N`, `$1`…`$9`) | 335 apariciones en ~150 scripts | argumento | real sin reproducir (CLI de la operadora, gravedad baja); muchos ya validan (`need_value`, `is_int`, regex) | pendiente por lotes |
| `read` desde salida de herramientas propias | 128 apariciones | stdout de scripts propios | constante en la muestra revisada | — |

### Pendientes que merecen un lote propio

- **CLI que un agente puede invocar con valores del modelo**: `operator-grant.sh:345` (`ttl`),
  `jwt-mint.sh:228` (`ttl`), `loop-budget-check.sh:156` (`--update-tokens`), `agent-time-budget.sh:57`,
  `orchestration-protocol.sh:306`, `fork-agents.sh:224`, `criticality-scoring.sh` (funciones con `$1..$5`
  llamadas desde fuera de `criticality-engine`). Arreglo uniforme: validar con regex al parsear la opción.
- **Ficheros de estado en `/tmp`**: además de la validación, moverlos a `${XDG_RUNTIME_DIR:-$HOME/.savia/run}`
  quita el vector entre usuarios de raíz (el lock de `propuestas-index-refresh` es una ruta fija).

## Arreglos

### En esta rama (commit `agent(fix): confidence-calibrate y contract-pin…`)

- `scripts/confidence-calibrate.sh`: una entrada cuyo `confidence` no es un entero 0-100 se ignora con aviso.
- `scripts/contract-pin.sh`: una versión no entera en el catálogo hace fallar `pin` (fail-closed).
- Test `tests/bats/test-arith-injection-scripts.bats`: **2/4 antes, 4/4 después**. La suite existente
  `tests/bats/test-contract-pin.bats` sigue en 48/48.

### Hooks: parche para la operadora

`.claude/` es ruta protegida para la edición del agente; el arreglo de los cuatro hooks va como parche en
`docs/evidence/barridos/20261127-barrido-aritmetica-hooks.patch` (incluye su test
`tests/hooks/test-arith-injection-state-files.bats`). `git apply --check` pasa sobre `ef702d97b`.

```bash
git apply docs/evidence/barridos/20261127-barrido-aritmetica-hooks.patch
bats tests/hooks/test-arith-injection-state-files.bats
```

Resultado con el test contra los hooks actuales: **4/8 (los cuatro payloads ejecutan)**; contra los hooks
parcheados: **8/8**.

## Límites del barrido

- El escáner es heurístico: no sigue valores entre ficheros ni a través de `source`. Un valor que llega
  validado por una función con otro nombre aparece como candidato (así salió `coherence-court`).
- Los 335 casos de argumento no se han reproducido uno a uno; se dejan clasificados por origen.
- No cubre TypeScript de `.opencode/` (fuera de la clase: es bash).
