---
version_bump: patch
section: Changed
---

### Changed

- Planificación: SE-543 (PROPOSED) extiende SE-466 con dos piezas. La primera ordena los avisos de dependencias por explotación real (catálogo KEV de CISA) y probable (EPSS de FIRST); los volcados públicos completos se descargan y se cruzan en local, sin consultas por CVE. La segunda es una vigía diaria en Pulse, que avisa en llano solo de lo nuevo en KEV o alto. EPSS nunca rebaja una severidad, y KEV solo endurece el gate. Solo spec, sin código.
- SE-543, revisión r1: el ejemplo 2 atribuye cada versión de pillow a su sitio y dice el arreglo (13.0.0); el id de la petición lleva una huella de (aviso, paquete, versión) y `nombre` ya no admite punto; las peticiones vigentes se conservan hasta su caducidad (AC-16). Comprobador `tests/se543_spec_check.py` con su bats.
