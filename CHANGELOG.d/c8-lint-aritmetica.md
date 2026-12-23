---
version_bump: patch
section: Fixed
---

### Fixed

- Corrige en origen los 9 hallazgos nuevos del lint de aritmética sin uint (attack-surface-map, check-daemon-auth, ci-bats-sombra-grupo, ecosystem-marketplace-watch, slm-data-prep, subagent-scope-guard-check): validan con `=~ ^[0-9]+$` antes de la aritmética. Los hallazgos nuevos del lint bajan de 19 a 10; el lint sigue saliendo con error: los 10 restantes ya estaban en `main` y quedan pendientes, sin añadirlos a la lista base.
- Retira 19 entradas muertas de la lista base: 8 de la primera pasada, 3 de la segunda (re-anchor-redlines, stop-quality-gate, validate-ci-local), 4 de agent-depth-limit (arreglo del límite de profundidad de subagentes) y 4 que dejó muertas #1836 (validate-critical-facts-cap y hashline-guard). Sin AVISO.

