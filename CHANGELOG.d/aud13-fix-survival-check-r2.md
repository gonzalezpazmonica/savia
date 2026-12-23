---
version_bump: patch
section: Fixed
---

### Fixed

- `fix-survival-check.sh` (revisión r2): una excepción real del programa Python (código 1) ya no se lee como «eliminado»; el programa captura `Exception` y sale con 2, de modo que el llamador falla cerrado. `git show` fija `--src-prefix=a/ --dst-prefix=b/`, así que `diff.srcPrefix`/`diff.dstPrefix` de la config ya no dan falsos eliminados. La cabecera documenta el motivo `change no longer present`.
