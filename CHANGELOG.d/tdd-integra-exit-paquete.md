---
version_bump: patch
section: Fixed
---

### Fixed

- Paquete de salida: `exit-package-generate.sh` omite el volcado del grafo salvo `--include-operational`, escanea el paquete entero (binarios incluidos) en busca de secretos y lo borra con `safe_rm_rf`, informando «NOT removed» si el borrado falla; `exit-independence-verify.sh` falla cerrado ante directorios ilegibles y enlaces simbólicos; `vaults-export.sh` no exporta enlaces simbólicos ni el destino de un fichero sustituido durante la copia. Tests cruzados de Codex en `tests/codex/test-exit-paquete-codex.bats`.
