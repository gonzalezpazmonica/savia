---
version_bump: patch
section: Fixed
---

### Fixed

- `android-adb-validate.sh`: si el registro de la operación chocaba con el límite de tamaño de fichero, el proceso moría por SIGXFSZ y salía con 153, que en Claude Code no bloquea (fallaba abierto). Ahora ignora esa señal, la escritura devuelve error y el hook bloquea con el código 2 de «fallo de registro». Test cruzado de Codex en `tests/structure/test-adb-validate-codex.bats`.
