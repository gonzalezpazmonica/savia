---
version_bump: patch
section: Fixed
---

### Fixed

- Dos suites de la integración #1822 se saltaban en CI y `ci-run-suites.sh` cuenta el skip como fallo. `test-dependency-scanner.bats` aísla el PATH (sin docker ni trivy) en vez de saltarse cuando el runner trae docker. `test-aud13-ronda3.bats` localiza `initdb` también en `/usr/lib/postgresql/<ver>/bin` (`tests/enterprise/pg-helper.bash`), donde lo deja la imagen de los runners, y comprueba el estado del `UPDATE` que antes no tenía aserción (vacuidad V2).
