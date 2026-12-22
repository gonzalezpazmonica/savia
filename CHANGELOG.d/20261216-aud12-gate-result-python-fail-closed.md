---
version_bump: patch
section: Fixed
---

### Fixed

- `gate_unknown_check` (`.claude/hooks/lib/gate-result.sh`, auditoría independiente de Codex, P2): si `python3` existía pero fallaba al leer el log, la función imprimía `PASS gate-unknown: 0 gates en unknown` y salía con 0. Ahora imprime `FAIL`, escribe el motivo en stderr y sale con 1. Con un log válido el comportamiento no cambia. Tests nuevos en `tests/test-gate-result-contract.bats`; el cambio del hook se entrega como parche porque los trabajadores no pueden editar `.claude/hooks/`.
