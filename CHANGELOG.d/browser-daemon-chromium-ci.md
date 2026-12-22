---
version_bump: patch
section: Fixed
---

### Fixed

- Las pruebas de Chromium del daemon de navegador corren en un job de CI propio, sin saltos, con Playwright 1.51.0 (Chromium 134.0.6998.35), Python 3.11.11 y bats v1.9.0 fijados. El job de BATS (incluido el modo FULL de `tests/run-all.sh`) y la sombra de BATS excluyen esa suite.
