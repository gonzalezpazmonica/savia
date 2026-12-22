---
version_bump: patch
section: Fixed
---

### Fixed

- El verificador del paquete de salida ya no puede dar por bueno un paquete con
  256 ficheros que fallan: cada comprobación responde solo «pasa» o «falla».
  El resumen final cuenta comprobaciones fallidas.
