# SE-459 — inventario y evidencia de S3

Fecha: 2026-12-24. La spec sigue APPROVED; nada de esto la marca como implementada.

## Estado por slice

| Slice | Estado |
|---|---|
| S1 (esquema y `approval-card.sh`) | Sin empezar. No existen el script ni `approval-card.md`. Hoy no tiene consumidor: SE-514 declara la fuente «Tarjeta de aprobación» (`projects/soul-continuity/src/attention/cola.ts:36`) sin nada que la alimente desde este script |
| S2 (grant de merge-sprint) | Fuera: la enmienda de 2026-11-09 la deja en SE-488 R1 |
| S3 (motivos de `dome-guard` bash y TS) | Aplicado en esta rama |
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

Base: `8538419c619947798e235ac90d9343aa93c9749e`. sha256 del parche: `df1bbde1d2f82c477b00e64fd50a3c5c2a8e6cd1b77bb2a8de6871ce7cb7a2b4`
(salida de `git diff --no-color --no-ext-diff --full-index <base> --` sobre los cinco ficheros). Objetos git
(antes..después):

| Fichero | Objetos |
|---|---|
| `.claude/hooks/dome-guard.sh` | `7e1eb4ba7..1569afc52` |
| `.claude/hooks/lib/dome_guard.py` | `5fd1f8c22..2a316d4d6` |
| `savia-gates/__tests__/dome-guard-cli.ts` | `9b8a9e0db..59b2b76f1` |
| `savia-gates/lib/dome-guard.ts` | `07883be43..e3a833619` |
| `savia-gates/lib/gates.ts` | `05b509e14..95f79c76f` |

Cifras de esos objetos:

- `tests/hooks/test-dome-guard-card.bats`: 16 de 16. Sin los arreglos de la última ronda fallan sus tres
  casos de tarjeta (herramienta desconocida, caracteres sin asignar, dos rutas).
- Las cinco suites `test-dome-guard*.bats`: 70 de 70.
- `bun test` de savia-gates, con límite de 60 s por test: 302 de 302. `tests/python/test_dome_guard.py`: 21 de 21.

Mientras este documento no esté en `main`, el último test de la suite comprueba que los objetos y el sha256
son los de la rama. Después es un registro fechado.

## Límites

`mcp-effect-guard` también responde «ask» y sigue sin tarjeta. La spec nombraba solo `dome-guard`;
S4 tendrá que decidir si le exige tarjeta o le basta con dar motivo.
