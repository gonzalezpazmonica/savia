# SE-448 S3 — ID estable de hallazgos y `third-party-directive`

Fecha: 2026-12-23 · Spec: `docs/specs/SE-448-external-content-leak-canary-urls.spec.md`. La spec sigue APPROVED: quedan S1, S2 y S4.

## Evidencia por criterio

| AC | Estado | Evidencia |
|---|---|---|
| AC1 (S0) | Hecho antes | `docs/evidence/SE-448-S0-render-surfaces.md` |
| AC2 (S1) | Pendiente | Falta confirmar cómo se muestra el enlace inerte, y D1/D2 |
| AC3, AC4 (S2) | Pendiente | D3 sin decidir |
| AC5 (S3) | Cubierto en el motor | `tests/bats/se448-s3-findings.bats`, casos «AC5» (incluye id desconocido, decisión no admitida y log ausente) |
| AC6 | Pendiente | Es el corpus de bloqueos de S1 y S2 |
| AC7 | Medido en este slice | `capability-entropy.py --check` PASS; `validate-ci-local.sh --quick` |
| AC8 (S4) | Pendiente | Sin empezar |
| AC9 (S3) | Parcial | Casos «AC9»: registra con id estable y no bloquea, con negativos. La segunda mitad («una petición de enviar a una URL sigue el camino de S2») no se puede cumplir sin S2: hoy solo se registra como `third-party-directive` con patrón `exfil` |

## Comportamiento

- `scripts/injection-scan.py`: `id` y `confidence` en cada hallazgo, aviso con el id, subcomando `decide`.
- El detector de directivas es el de S0 (`scripts/se448/third-party-directives.py`, `first_directive`). Aquí no salta bloques vallados.
- Ningún patrón ni umbral de veredicto cambia: paridad bash/TypeScript sin modificar. El registro de directivas añade tiempo dentro del `timeout 8` del hook; está acotado a 256 KiB por llamada, pero no es cero: una orden que ya estuviera al borde del tope puede pasarlo.
- OpenCode nativo: el guard TypeScript no escribía el registro de auditoría. El registro llega con un parche de `.opencode/plugins`, probado en copia y sin aplicar en esta rama.

## Límites

- La decisión anotada no está autenticada ni modifica el guard.
- La heurística da positivos con documentación legítima para agentes (ver S0, §3) y solo mira los primeros 256 KiB de cada llamada, repartidos entre sus rutas.
- Latencia sin medir como criterio de activación.
