---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de las fusiones: pruebas pendientes de activar para dos huecos del ejecutor de fusiones (la CI de main y los checks obligatorios daban «verde» ante estados desconocidos o lecturas con error, y el permiso de fusión no se revisaba otra vez tras leer los metadatos). El arreglo va como parche aparte porque el fichero está protegido; la operadora lo aplica y activa las pruebas.
