# SE-459 — inventario y evidencia de S3

Fecha: 2026-12-24. La spec sigue APPROVED; nada de esto la marca como implementada.

## Estado por slice

| Slice | Estado |
|---|---|
| S1 (esquema y `approval-card.sh`) | Sin empezar. No existen el script ni `approval-card.md`. Hoy no tiene consumidor: SE-514 declara la fuente «Tarjeta de aprobación» (`projects/soul-continuity/src/attention/cola.ts:36`) sin nada que la alimente desde este script |
| S2 (grant de merge-sprint) | Fuera: la enmienda de 2026-11-09 la deja en SE-488 R1 |
| S3 (motivos de `dome-guard` bash y TS) | Preparado y probado, **sin aplicar**: toca `.claude/hooks/` y va como parche aparte |
| S4 (lint de «ask») | Sin empezar |

## Estado por criterio

| AC | Estado |
|---|---|
| AC1, AC2 | Pendientes (S1) |
| AC3, AC4 | Fuera (S2, en SE-488) |
| AC5 | Pasa con el parche aplicado; no se cumple en `main` |
| AC6 | Pendiente (S4) |

## Qué hace el parche

Todo «ask» de `dome-guard` añade al motivo tres líneas de 70 caracteres como máximo: `Efecto`,
`Dónde` y `Reversible`. Lo que el guard no reconoce se declara desconocido y no reversible. La ruta
es dato ajeno: se le quitan los caracteres de control y se corta por la izquierda. Los avisos de
retransmisión (solo TS, SE-462) ya dicen destino y reversibilidad y no cambian; `deny` tampoco.

En OpenCode un «ask» se aplica como bloqueo (el motor no pasa `permission.ask` a los plugins), así
que la tarjeta se ve en el mensaje de error.

## Pruebas, sobre una copia con el cambio

- `tests/hooks/test-dome-guard-card.bats` (nuevo): 6 de 7 en rojo antes, 7 de 7 después.
- Las cinco suites `test-dome-guard*.bats`: 60 de 61. El fallo es del pin `settings-hooks`, que
  exige la ruta del repo y la copia está en otra; el mismo test pasa en el repo.
- `bun test` de savia-gates: 302 de 302. `tests/python/test_dome_guard.py`: 21 de 21.
- `scripts/validate-ci-local.sh --quick`: 19 pasados, 0 fallos. `lint-dato-en-filtro`: 0 nuevos.

## Límites

`mcp-effect-guard` también responde «ask» y sigue sin tarjeta. La spec nombraba solo `dome-guard`;
S4 tendrá que decidir si le exige tarjeta o le basta con dar motivo.
