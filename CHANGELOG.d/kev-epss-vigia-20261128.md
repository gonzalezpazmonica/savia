---
version_bump: patch
section: Changed
---

### Changed

- Planificación: SE-543 (PROPOSED) extiende SE-466 con dos piezas. La primera ordena los avisos de dependencias por explotación real (catálogo KEV de CISA) y probable (EPSS de FIRST); los volcados públicos completos se descargan y se cruzan en local, sin consultas por CVE. La segunda es una vigía diaria en Pulse, que avisa en llano solo de lo nuevo en KEV o alto. EPSS nunca rebaja una severidad, y KEV solo endurece el gate. Solo spec, sin código.
