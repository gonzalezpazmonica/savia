---
version_bump: minor
section: Changed
---

### Changed

- **`scripts/learning-autonomy.sh`** (SE-497 S7, enmienda D4 2026-12-01): ninguna cifra suelta da L2/L3. Sin evidencia, `p_consistent` solo fija un techo de L1 y `--history-ok`/`--human-ok` no conceden nada. Con `--evidence`, el nivel lo decide `scripts/learning-autonomy-criterio.py` combinando veredictos independientes ligados a SHA (cota Wilson del HOLD P0/P1), regresiones tras fusión, cobertura y mutación, incidentes y `p_consistent` fechado, con histéresis, caducidad por fuente, permanencia mínima y fail-closed. El nivel es informativo; `savia-orchestrator.sh` lo pasa con `SAGI_AUTONOMY_EVIDENCE/STATE/NOW`.
