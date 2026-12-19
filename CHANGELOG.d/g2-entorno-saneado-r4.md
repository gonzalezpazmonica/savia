---
version_bump: patch
section: Security
---

### Security

- G2 construye el entorno de git y gh desde cero y ancla el repositorio (HOLD #1796 r3-r2): `GIT_DIR`, `GIT_CONFIG_COUNT/KEY/VALUE` con `insteadOf` o un `HOME` con `insteadOf` global cambiaban el remoto que leía G2 y con él el repositorio donde la revisora «tiene write», y la puerta daba PASS. Ahora git y gh reciben solo `PATH`, el HOME real y `LANG`; `origin` se lee de la config local y debe coincidir con `ANCHOR_REPOS`. Si el llamante fija `G2_*`, una `GIT_*` con efecto, `GH_TOKEN`, `GITHUB_TOKEN`, `GH_HOST`, un `GH_CONFIG_DIR` no estándar o reescribe `origin` por config global, G2 bloquea con el mensaje «entorno manipulado» (antes ignoraba `G2_*` en silencio). Contrato nuevo: un `GH_TOKEN` en el entorno bloquea G2.
