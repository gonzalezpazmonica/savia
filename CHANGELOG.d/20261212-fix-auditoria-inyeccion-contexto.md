---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de inyección de contexto: un enlace simbólico dentro del repo que apunta fuera ya no hereda el nivel de confianza interno (se clasifica por el destino real), y quedan escritos los tests de los hallazgos de sello de origen, fichero de entorno y JSON del arranque. Los arreglos de los hooks van en un parche aparte para que los aplique la orquestadora.
