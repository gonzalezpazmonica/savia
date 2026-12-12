---
version_bump: patch
section: Fixed
---

### Fixed

- El control de pruebas previas (tdd-gate) y el guard de contratos sellados pasan a fallar cerrado tras la auditoría externa: entrada JSON rota, allowlist o jq ausentes, rutas con `..`, extensiones en mayúsculas o fuera de la lista antigua, y test homónimo de otro paquete. Los tests nuevos cubren cada caso, incluidas las disposiciones .NET `Proj/` + `Proj.Tests/` (espejo o proyecto de test plano, `Proj.FunctionalTests` incluido), la carpeta `__tests__` del directorio padre y Maven con paquete antecesor (que no deben bloquearse) y el test de un subdirectorio homónimo de otro paquete (que sí). Límites documentados: un test en `tests/Company/Proj/` para `src/Proj/` bloquea, y `tests/Feature/` de Laravel no se reconoce. Siguen pendientes de decisión la señal de aprobación del marcador [contract-change], la política de tests no sellados y qué hacer con extensiones desconocidas.
