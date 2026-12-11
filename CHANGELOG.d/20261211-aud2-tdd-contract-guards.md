---
version_bump: patch
section: Fixed
---

### Fixed

- Tests nuevos para el control de pruebas previas (tdd-gate) y el guard de contratos sellados tras la auditoría externa: rutas con `..`, extensiones en mayúsculas, test homónimo de otro paquete, JSON roto, allowlist o jq ausentes. El arreglo de los hooks va como parche aparte; la señal de aprobación del marcador [contract-change] queda pendiente de decisión.
