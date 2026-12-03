# Auditor de tests: @test de una línea (lección L8)

## Problema

`scripts/test-auditor-engine.py` solo reconocía un `@test` cuando la línea acababa en `{`. Los tests escritos en una línea (`@test "x" { [[ -f "$F" ]]; }`) no se analizaban, y tampoco los que llevan comillas dentro del nombre (`@test "genera "$F"" {`, que bats acepta). `ci-test-quality-gate.sh` usa este motor, así que una aserción anulada (`|| true`, `true` tras un `run`) en esos tests no bloqueaba. Es la clase L8: un detector que oculta los tests que debía analizar.

## Arreglo

- La cabecera del `@test` se lee como lo hace bats: el nombre es una palabra de shell y acaba en la primera `{` fuera de comillas.
- Si el cuerpo cierra en la misma línea, se recorre respetando comillas, `${…}`, `$(…)` y grupos `{ …; }`. Una llave dentro de una cadena no cierra el cuerpo. Se parte en `;` de primer nivel para que cada sentencia se analice igual que una línea del cuerpo multilínea. Los compuestos (`if … fi`, `for … done`, `case`) se quedan en una sola sentencia.
- Si el cuerpo abre en la línea del `@test` y cierra más abajo, la primera línea cuenta como cuerpo y se sigue hasta la `}`.
- `setup()` se distingue por tipo de bloque, no por el nombre: un `@test` llamado `…()` ya no se toma por `setup()`.
- El informe de `audit` incluye `units_analyzed`.

## Invariante de conteo

En `tests/test-auditor-engine-una-linea.bats`, para cada `.bats` de `tests/`, las unidades del motor tienen que coincidir con `grep -cE '^@test '`.

- En main fallan **87 ficheros** (2207 unidades analizadas frente a 2588 `@test`). En todo `tests/`, el motor de main ve 24065 unidades y `grep` cuenta 24447 `@test`; con la rama son 24446 (la diferencia de 1 es la exclusión de abajo).
- En la rama no falla ninguno, sobre 1067 ficheros.
- Exclusión explícita, cuya necesidad también se comprueba: `tests/structure/test-se404-g13-v2.bats`. Tiene un `@test` generado dentro de un heredoc que grep cuenta, pero no es un test del fichero.

## Efecto medido

Medido con el motor de main y con el de la rama sobre el mismo árbol:

- Unidades analizadas: 2207 → 2588 (+381) en los 87 ficheros que fallan el invariante en main; es la suma de la tabla de abajo. Una versión anterior de este informe decía 2458 → 2827 (+369), cifra que no sale de ninguna medida reproducible.
- Hallazgos V1/V2 (los que bloquean) en el escaneo de repo: 0 → 0. Los 381 tests que ahora se ven no tienen aserciones anuladas, y `.ci-baseline/test-vacuity.count` (0) sigue cumpliéndose. **Ningún gate se pone rojo** y no se ha tocado ningún umbral ni ninguna línea base.
- Puntuación (`total`) y `certified`: sin cambios en ningún fichero. Los nueve criterios miran el fichero entero, no los bloques, así que el arreglo solo afecta al análisis de vacuidad.
- V3 (débiles, informativos): 106 → 106.
- Prueba de que ahora bloquea: en una copia de `tests/test-se496-authority-kernel.bats`, la línea 38 se cambió a `{ run $X check D01; [ "$output" = "OK" ] || true; }`. El motor de main informa `[]` y el de la rama, `V1` en la línea 38.

## Ficheros afectados

| Fichero | Unidades antes | Unidades después | Puntuación antes → después | Certificado | V1/V2 antes → después | V3 antes → después |
|---|---:|---:|---|---|---|---|
| `tests/test-se496-authority-kernel.bats` | 12 | 33 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/bats/test-se527-huecos-verificadores.bats` | 20 | 40 | 68 → 68 | no | 0 → 0 | 0 → 0 |
| `tests/test-agent-size-remediation-plan.bats` | 15 | 30 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-bertopic-probe.bats` | 10 | 23 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-reranker-probe.bats` | 14 | 26 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-rule-manifest-integrity.bats` | 15 | 27 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-memvid-probe.bats` | 10 | 21 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-python-sbom.bats` | 11 | 22 | 80 → 80 | sí | 0 → 0 | 0 → 0 |
| `tests/test-specs-frontmatter-normalize.bats` | 23 | 34 | 95 → 95 | sí | 0 → 0 | 2 → 2 |
| `tests/test-uint-lib.bats` | 15 | 26 | 60 → 60 | no | 0 → 0 | 0 → 0 |
| `tests/contracts/test-permissions-wildcard-audit.bats` | 15 | 25 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-changelog-consolidate-if-needed.bats` | 15 | 25 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-mcp-security-audit.bats` | 18 | 28 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-permissions-wildcard-audit.bats` | 15 | 25 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-security-audit-all.bats` | 9 | 19 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-oumi-probe.bats` | 11 | 20 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-block-gitignored-references.bats` | 28 | 36 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/test-hook-injection-audit.bats` | 25 | 33 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-spec-id-duplicates-check.bats` | 18 | 26 | 92 → 92 | sí | 0 → 0 | 0 → 0 |
| `tests/test-learning-recall-hook.bats` | 19 | 24 | 70 → 70 | no | 0 → 0 | 0 → 0 |
| `tests/test-spec-approval-gate.bats` | 19 | 24 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/bats/test-court-aritmetica-codex.bats` | 41 | 45 | 88 → 88 | sí | 0 → 0 | 24 → 24 |
| `tests/test-agents-catalog-sync.bats` | 26 | 30 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-baseline-tighten.bats` | 17 | 21 | 83 → 83 | sí | 0 → 0 | 1 → 1 |
| `tests/test-block-commit-to-main.bats` | 29 | 33 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-claude-md-drift-check.bats` | 23 | 27 | 94 → 94 | sí | 0 → 0 | 0 → 0 |
| `tests/test-rule-orphan-detector.bats` | 16 | 20 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-slm-dispatcher.bats` | 26 | 30 | 98 → 98 | sí | 0 → 0 | 2 → 2 |
| `tests/test-agent-size-audit.bats` | 41 | 44 | 95 → 95 | sí | 0 → 0 | 0 → 0 |
| `tests/test-audit-all-bats.bats` | 35 | 38 | 97 → 97 | sí | 0 → 0 | 0 → 0 |
| `tests/test-opus47-calibration-scorecard.bats` | 42 | 45 | 98 → 98 | sí | 0 → 0 | 0 → 0 |
| `tests/test-opus47-compliance.bats` | 38 | 41 | 98 → 98 | sí | 0 → 0 | 0 → 0 |
| `tests/test-pbi-history-capture.bats` | 30 | 33 | 95 → 95 | sí | 0 → 0 | 13 → 13 |
| `tests/test-spec-status-drift-audit.bats` | 23 | 26 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-sycophancy-strip.bats` | 20 | 23 | 79 → 79 | no | 0 → 0 | 0 → 0 |
| `tests/test-vaults-backup.bats` | 13 | 16 | 96 → 96 | sí | 0 → 0 | 0 → 0 |
| `tests/test-acm-turn-marker.bats` | 35 | 37 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-agent-dispatch-validate.bats` | 49 | 51 | 96 → 96 | sí | 0 → 0 | 0 → 0 |
| `tests/test-agent-hook-premerge.bats` | 30 | 32 | 86 → 86 | sí | 0 → 0 | 0 → 0 |
| `tests/test-agent-tool-call-validate.bats` | 33 | 35 | 96 → 96 | sí | 0 → 0 | 0 → 0 |
| `tests/test-agent-trace-log.bats` | 29 | 31 | 90 → 90 | sí | 0 → 0 | 17 → 17 |
| `tests/test-android-adb-validate.bats` | 39 | 41 | 92 → 92 | sí | 0 → 0 | 0 → 0 |
| `tests/test-ast-comprehend-hook.bats` | 23 | 25 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-ast-quality-gate-hook.bats` | 24 | 26 | 90 → 90 | sí | 0 → 0 | 1 → 1 |
| `tests/test-bash-output-compress.bats` | 28 | 30 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-block-branch-switch-dirty.bats` | 62 | 64 | 91 → 91 | sí | 0 → 0 | 0 → 0 |
| `tests/test-competence-tracker.bats` | 34 | 36 | 88 → 88 | sí | 0 → 0 | 15 → 15 |
| `tests/test-compress-agent-output.bats` | 27 | 29 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-config-reload.bats` | 26 | 28 | 92 → 92 | sí | 0 → 0 | 0 → 0 |
| `tests/test-cwd-changed-hook.bats` | 27 | 29 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/test-data-sovereignty-audit.bats` | 25 | 27 | 92 → 92 | sí | 0 → 0 | 5 → 5 |
| `tests/test-data-sovereignty-gate.bats` | 31 | 33 | 89 → 89 | sí | 0 → 0 | 0 → 0 |
| `tests/test-dual-estimation-gate.bats` | 31 | 33 | 92 → 92 | sí | 0 → 0 | 0 → 0 |
| `tests/test-emergency-mode-readiness.bats` | 28 | 30 | 94 → 94 | sí | 0 → 0 | 1 → 1 |
| `tests/test-emotional-regulation-monitor.bats` | 22 | 24 | 90 → 90 | sí | 0 → 0 | 7 → 7 |
| `tests/test-file-changed-staleness.bats` | 24 | 26 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-gaia-benchmark-harness.bats` | 23 | 25 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/test-gitagent-export.bats` | 21 | 23 | 84 → 84 | sí | 0 → 0 | 0 → 0 |
| `tests/test-hook-latency-audit.bats` | 24 | 26 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/test-instructions-tracker.bats` | 25 | 27 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-live-progress-hook.bats` | 34 | 36 | 93 → 93 | sí | 0 → 0 | 1 → 1 |
| `tests/test-memory-auto-capture.bats` | 28 | 30 | 91 → 91 | sí | 0 → 0 | 1 → 1 |
| `tests/test-memory-prime-hook.bats` | 31 | 33 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-memory-verified-gate.bats` | 31 | 33 | 94 → 94 | sí | 0 → 0 | 0 → 0 |
| `tests/test-mutation-audit.bats` | 25 | 27 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-pdf-extract-probe.bats` | 16 | 18 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-portfolio-deps-status.bats` | 20 | 22 | 83 → 83 | sí | 0 → 0 | 0 → 0 |
| `tests/test-post-edit-lint.bats` | 35 | 37 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-post-report-write.bats` | 32 | 34 | 87 → 87 | sí | 0 → 0 | 11 → 11 |
| `tests/test-post-tool-failure-log.bats` | 37 | 39 | 98 → 98 | sí | 0 → 0 | 2 → 2 |
| `tests/test-pre-commit-review.bats` | 18 | 20 | 83 → 83 | sí | 0 → 0 | 2 → 2 |
| `tests/test-prompt-hook-commit.bats` | 27 | 29 | 86 → 86 | sí | 0 → 0 | 0 → 0 |
| `tests/test-se269-llms-txt.bats` | 19 | 21 | 90 → 90 | sí | 0 → 0 | 0 → 0 |
| `tests/test-session-end-memory.bats` | 27 | 29 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-session-end-snapshot.bats` | 22 | 24 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-stop-memory-extract.bats` | 25 | 27 | 92 → 92 | sí | 0 → 0 | 0 → 0 |
| `tests/test-stop-quality-gate.bats` | 32 | 34 | 91 → 91 | sí | 0 → 0 | 0 → 0 |
| `tests/test-stress-awareness-nudge.bats` | 39 | 41 | 91 → 91 | sí | 0 → 0 | 0 → 0 |
| `tests/test-subagent-lifecycle.bats` | 27 | 29 | 94 → 94 | sí | 0 → 0 | 0 → 0 |
| `tests/test-task-lifecycle.bats` | 29 | 31 | 94 → 94 | sí | 0 → 0 | 0 → 0 |
| `tests/test-test-auditor-sweep.bats` | 32 | 34 | 85 → 85 | sí | 0 → 0 | 0 → 0 |
| `tests/test-token-tracker-middleware.bats` | 28 | 30 | 91 → 91 | sí | 0 → 0 | 0 → 0 |
| `tests/test-tool-call-healing.bats` | 35 | 37 | 93 → 93 | sí | 0 → 0 | 0 → 0 |
| `tests/test-user-prompt-intercept.bats` | 32 | 34 | 87 → 87 | sí | 0 → 0 | 0 → 0 |
| `tests/test-baseline-integrity.bats` | 19 | 20 | 88 → 88 | sí | 0 → 0 | 0 → 0 |
| `tests/test-nightly-bats-run.bats` | 20 | 21 | 62 → 62 | no | 0 → 0 | 0 → 0 |
| `tests/test-pr-wait.bats` | 10 | 11 | 86 → 86 | sí | 0 → 0 | 0 → 0 |
