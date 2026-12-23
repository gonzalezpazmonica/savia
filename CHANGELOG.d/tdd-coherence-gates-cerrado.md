---
version_bump: patch
section: Fixed
---

- `coherence-gates.sh` falla cerrado sin política legible o sin los seis gates requeridos; `coherence-court.sh score` exige exactamente cuatro contadores (omitidos, vacíos o sobrantes ya no aprueban); `coherence-closure-status.py` marca como no verificada la evidencia que sale de un log aportado a mano. Tests de Codex en `tests/codex/test-coherence-gates-codex.bats`.
