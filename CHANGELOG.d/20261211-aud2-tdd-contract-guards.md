---
version_bump: patch
section: Fixed
---

### Fixed

- El control de pruebas previas (tdd-gate) y el guard de contratos sellados pasan a fallar cerrado tras la auditoría externa: entrada JSON rota, allowlist o jq ausentes, rutas con `..`, extensiones en mayúsculas o fuera de la lista antigua, y test homónimo de otro paquete. Los tests nuevos cubren cada caso, incluida la disposición .NET `Proj/` + `Proj.Tests/` (que no debe bloquearse) y el test de un subdirectorio homónimo (que sí). Siguen pendientes de decisión la señal de aprobación del marcador [contract-change], la política de tests no sellados y qué hacer con extensiones desconocidas.
