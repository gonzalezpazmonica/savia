---
version_bump: patch
section: Fixed
---

### Fixed

- Corrige en origen los 9 hallazgos nuevos del lint de aritmética sin uint (attack-surface-map, check-daemon-auth, ci-bats-sombra-grupo, ecosystem-marketplace-watch, slm-data-prep, subagent-scope-guard-check): validan con `=~ ^[0-9]+$` antes de la aritmética. El lint sale con rc=0.
- Retira 12 entradas muertas de la lista base (9 de la primera pasada y 3 más: re-anchor-redlines, stop-quality-gate, validate-ci-local). Sin AVISO.

