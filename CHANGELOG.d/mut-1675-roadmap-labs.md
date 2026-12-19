---
version_bump: patch
section: Fixed
---

### Fixed

- `roadmap validate` (comprobación 7b, SE-378 §3): tras la primera IMPLEMENTED de una iniciativa, cualquier estado que no sea IMPLEMENTED ni una salida legítima (SUPERSEDED, RETIRED, REJECTED, DEFERRED) cuenta como vuelta atrás. Antes solo se miraban IDEA, PROPOSED, APPROVED e IMPLEMENTING, y estados no canónicos como APPROVED_WITH_CONCERNS o IMPLEMENTED_PENDING_HUMAN_REVIEW pasaban sin aviso. El LOG.md real sigue en PASS. Auditoría de mutación de #1675 en `docs/evidence/mutacion/pr1675-roadmap-labs.md`; tests en `tests/test-roadmap-labs-mutantes.bats`.
