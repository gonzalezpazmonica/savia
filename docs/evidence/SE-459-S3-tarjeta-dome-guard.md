# SE-459 — inventario y evidencia de S3

Fecha: 2026-12-24. La spec sigue APPROVED; nada de esto la marca como implementada.

## Estado por slice

| Slice | Estado |
|---|---|
| S1 (esquema y `approval-card.sh`) | Sin empezar. No existen el script ni `approval-card.md`. Hoy no tiene consumidor: SE-514 declara la fuente «Tarjeta de aprobación» (`projects/soul-continuity/src/attention/cola.ts:36`) sin nada que la alimente desde este script |
| S2 (grant de merge-sprint) | Fuera: la enmienda de 2026-11-09 la deja en SE-488 R1 |
| S3 (motivos de `dome-guard` bash y TS) | Aplicado en esta rama, con los mismos objetos git que se probaron en la copia temporal |
| S4 (lint de «ask») | Sin empezar |

## Estado por criterio

| AC | Estado |
|---|---|
| AC1, AC2 | Pendientes (S1) |
| AC3, AC4 | Fuera (S2, en SE-488) |
| AC5 | Se cumple en esta rama (`tests/hooks/test-dome-guard-card.bats`) |
| AC6 | Pendiente (S4) |

## Qué hace el cambio

Todo «ask» de `dome-guard` añade al motivo tres líneas de 70 caracteres como máximo: `Efecto`,
`Dónde` y `Reversible`. Lo que el guard no reconoce se declara desconocido y no reversible. La ruta
es dato ajeno: se le quitan los caracteres de control y se corta por la izquierda. Los avisos de
retransmisión (solo TS, SE-462) ya dicen destino y reversibilidad y no cambian; `deny` tampoco.

En OpenCode un «ask» se aplica como bloqueo (el motor no pasa `permission.ask` a los plugins), así
que la tarjeta se ve en el mensaje de error.

## Pruebas, sobre una copia con el cambio

Base: `8538419c619947798e235ac90d9343aa93c9749e`. sha256 del parche: `5d0f6f59e109ba60015c991eef4db55faded50c18f12b4baf5c60a9b3cd64032`
(salida de `git diff` de los cinco ficheros sobre la rama). Objetos git probados y aplicados (antes..después):

| Fichero | Objetos |
|---|---|
| `.claude/hooks/dome-guard.sh` | `7e1eb4ba7..1569afc52` |
| `.claude/hooks/lib/dome_guard.py` | `5fd1f8c22..fed43be69` |
| `savia-gates/__tests__/dome-guard-cli.ts` | `9b8a9e0db..2cc95e9a3` |
| `savia-gates/lib/dome-guard.ts` | `07883be43..cd3522209` |
| `savia-gates/lib/gates.ts` | `05b509e14..1ac42be87` |

Las cifras siguientes son de la copia temporal; los objetos aplicados aquí son idénticos.

- `tests/hooks/test-dome-guard-card.bats` (nuevo): 6 de 7 en rojo antes, 7 de 7 después.
- Las cinco suites `test-dome-guard*.bats`: 60 de 61. El fallo es del pin `settings-hooks`, que
  exige la ruta del repo y la copia está en otra; el mismo test pasa en el repo.
- `bun test` de savia-gates: 302 de 302. `tests/python/test_dome_guard.py`: 21 de 21.
- `scripts/validate-ci-local.sh --quick`: 19 pasados, 0 fallos. `lint-dato-en-filtro`: 0 nuevos.

## Límites

`mcp-effect-guard` también responde «ask» y sigue sin tarjeta. La spec nombraba solo `dome-guard`;
S4 tendrá que decidir si le exige tarjeta o le basta con dar motivo.
