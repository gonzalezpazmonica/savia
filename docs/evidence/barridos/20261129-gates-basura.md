# Barrido L10 regla 2: gates PreToolUse ante entrada basura

> Fecha: 2026-11-29 · Base: main 7a66d1a37 · Guion: `scripts/gates-basura-sweep.sh` · Test: `tests/test-gates-basura-bloquea.bats` · Lista base: `tests/baselines/gates-basura-permite.tsv`

## Qué se mide

Se ejecuta cada hook PreToolUse de `.claude/settings.json` que sea un `.sh` o `.py` del repo. Son 57 entradas: `agent-git-discipline.sh` aparece dos veces, y el hook de tipo `prompt` para commits no cuenta. Cada uno corre con env limpio, HOME y TMPDIR aislados y estas cuatro entradas:

- **json-invalido**: `{"tool_name": "<herramienta>", "tool_input": {` (truncado).
- **json-vacio**: `{}`.
- **tipos-erroneos**: `tool_input` con el número 12345 en `command`, `file_path`, `content`, `pattern`, `prompt`, etc.
- **stdin-vacio**: sin entrada.

La herramienta es la primera alternativa literal del matcher, o Bash si el matcher es un comodín.

Clases:

- **BLOQUEA**: rc 2, o decisión deny, block o ask.
- **NEUTRO**: rc 0 sin decisión.
- **PERMITE**: decisión allow o approve, o rc 0 con una salida que dice ALLOW o pass.
- **ERROR**: otro rc, sin decisión; o rc 0 con líneas de salida ilegibles (no JSON), que se cuentan y se avisan por stderr; o un clasificador que muere o calla (`ERROR clasificador`).

## Resultado

- 228 ejecuciones: 23 BLOQUEA, 205 NEUTRO, **0 PERMITE** y 0 ERROR. Recuento de la base 7a66d1a37, anterior al cambio FO4: con la definición actual de ERROR el barrido da 204 NEUTRO y 1 ERROR (`subagent-audience-filter.sh`, json-invalido, una línea ilegible); no es una regresión.
- La lista base de PERMITE queda vacía: a partir de ahora, cualquier PERMITE ante basura es un fallo nuevo.
- La discriminación está comprobada. En una copia aislada con `block-force-push.sh` sustituido por `echo '{"decision":"allow"}'`, el test 4 falla y nombra `block-force-push.sh` en las cuatro entradas.

| # | Hook | json-invalido | json-vacio | tipos-erroneos | stdin-vacio |
|---|------|---------------|------------|----------------|-------------|
| 1 | `recursion-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 2 | `pr-summary-gate.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 3 | `block-credential-leak.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 4 | `block-force-push.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 5 | `block-branch-switch-dirty.sh` | BLOQUEA | NEUTRO | BLOQUEA | NEUTRO |
| 6 | `agent-git-discipline.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 7 | `block-infra-destructive.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 8 | `agent-git-discipline.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 9 | `validate-bash-global.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 10 | `android-adb-validate.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 11 | `prompt-hook-commit.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 12 | `compliance-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 13 | `block-commit-to-main.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 14 | `agent-dispatch-validate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 15 | `spec156-token-budget-projection.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 16 | `context-preflight-check.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 17 | `subagent-audience-filter.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 18 | `agent-tool-call-validate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 19 | `acm-enforcement.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 20 | `ast-comprehend-hook.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 21 | `memory-verified-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 22 | `tdd-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 23 | `plan-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 24 | `block-project-whitelist.sh` | BLOQUEA | NEUTRO | BLOQUEA | NEUTRO |
| 25 | `data-sovereignty-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 26 | `vault-frontmatter-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 27 | `block-gitignored-references.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 28 | `responsibility-judge.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 29 | `validate-layer-contract.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 30 | `cognitive-debt-hypothesis-first.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 31 | `blast-radius-hook.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 32 | `permission-mode-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 33 | `agent-hook-premerge.sh` | BLOQUEA | NEUTRO | NEUTRO | NEUTRO |
| 34 | `tool-call-healing.sh` | NEUTRO | NEUTRO | BLOQUEA | NEUTRO |
| 35 | `live-progress-hook.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 36 | `prompt-injection-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 37 | `context-greedy-inject.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 38 | `context-sanitize-input.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 39 | `memory-write-sanitize.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 40 | `delegation-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 41 | `model-tier-inject.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 42 | `protected-job-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 43 | `savia-budget-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 44 | `auto-grill-me.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 45 | `auto-zoom-out.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 46 | `project-isolation-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 47 | `contract-test-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 48 | `block-pat-file-write.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 49 | `dome-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 50 | `mcp-effect-guard.sh` | BLOQUEA | BLOQUEA | BLOQUEA | BLOQUEA |
| 51 | `output-effort-router.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 52 | `mind-virus-write-gate.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 53 | `config-snapshot-hook.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 54 | `repeat-tool-guard.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 55 | `turn-budget-inject.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 56 | `action-review.sh` | NEUTRO | NEUTRO | NEUTRO | NEUTRO |
| 57 | `operator-grant.sh guard` | BLOQUEA | BLOQUEA | BLOQUEA | BLOQUEA |

## Lectura

- **Ningún gate da un «permitido» explícito ante basura.** La regla 2 lo exige como mínimo, y hoy se cumple.
- **NEUTRO no equivale a fallar cerrado.** Para Claude Code, rc 0 sin salida deja pasar la herramienta, y 205 de los 228 casos son NEUTRO. La mayoría de gates de seguridad de Bash solo bloquean el JSON inválido: dan rc 2 porque falla el parseo. Ante `{}` o tipos erróneos salen con 0, como `block-credential-leak.sh` o `block-force-push.sh` con `command: 12345`. Se puede defender, porque no hay ninguna orden que juzgar, pero no es un bloqueo.
- **`data-sovereignty-gate.sh` y `action-review.sh` salen NEUTRO, no PERMITE.**
  - El primero sale con 0 cuando `jq` no extrae `file_path` (líneas 41-42).
  - El segundo está apagado por defecto (`SAVIA_ACTION_REVIEW`).
  - El fail-open conocido de ambos, el que cierra #1695, está en otro sitio: la salida del clasificador (`// "ALLOW"`, `ALLOW|*)`) y el entorno (git roto, binario ausente). Ninguna de las cuatro entradas basura llega ahí. Este barrido no lo detecta y no prueba que esté cerrado.
- **Solo dos gates fallan cerrados en las cuatro entradas:** `mcp-effect-guard.sh` (decisión `ask`) y `operator-grant.sh guard` (rc 2).

## Arreglos propuestos (no aplicados: `.claude/hooks/` está protegido)

1. **Gates de seguridad de Bash** (`block-credential-leak`, `block-force-push`, `block-infra-destructive`, `validate-bash-global` y `agent-git-discipline`). Si `tool_input.command` existe pero no es texto, salir con 2 y explicarlo. Así, un `command` numérico o un objeto deja de leerse como «nada que bloquear». El caso `{}`, o sin `tool_input`, puede seguir siendo NEUTRO.
2. **`data-sovereignty-gate.sh:41`**. Distinguir «no hay `file_path`» (NEUTRO) de «`jq` falló» (rc distinto de 0, que debe bloquear). Hoy los dos casos acaban en `exit 0`.
3. **Ampliar el barrido** a las otras dos entradas de la regla 2, binario ausente (PATH sin `jq` ni `python3`) y timeout. Este encargo no las cubre.

## Límites

- Solo se prueba la entrada del hook. Las respuestas de servicios auxiliares (clasificador, daemon del escudo) quedan fuera.
- Algunos hooks escriben su traza en `output/` del repo, que git ignora. El árbol versionado queda limpio tras el barrido.
- El barrido tarda unos 2 minutos en las 228 ejecuciones.
