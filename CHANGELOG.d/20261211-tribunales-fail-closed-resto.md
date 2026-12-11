---
version_bump: patch
section: Fixed
---

### Fixed

- Tribunales fail-closed (auditoría de Codex sobre bc04e00, P1 3-6). `scripts/tribunal-async-runner.sh`: el estado del juez se captura sin `if !` (antes `$?` valía 0 y un fallo o timeout acababa en PASS), solo PASS pasa y la lista vacía sale con 3 (NOT_EVALUABLE) en vez de 0. `scripts/tribunal-tiered-runner.sh`: salida no JSON, nombre de juez distinto, juez ausente o resultado de tier 1 ausente bloquean en vez de contar como PASS. `scripts/recommendation-tribunal/aggregate.sh`: sin ningún score numérico y sin veto sale con 4 en vez de PASS, y solo cuentan scores entre 0 y 100 (un 5000 ya no infla la media). Pendiente de decisión: el quórum mínimo de scores válidos y el «dry run» PASS sin `run-judge.sh`. Tests: `tests/test-tribunales-fail-closed-resto.bats` (17 tests; con el código de main, 11 de los 14 primeros están en rojo y pasan después; los tres últimos cubren nombre de juez distinto, veto no booleano y resultado de tier 1 ausente, y cada uno falla si se quita su comprobación); los tests de SPEC-159 y de nombres hostiles que codificaban el exit 0 pasan a exigir 3 y 1.
