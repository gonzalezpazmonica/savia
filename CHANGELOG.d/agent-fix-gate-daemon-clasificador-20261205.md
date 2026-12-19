---
version_bump: patch
section: Fixed
---

### Fixed

- Gate de soberanía de datos (revisión Codex de la PR #1774): una respuesta del daemon de Shield solo cuenta como decisión si es un objeto JSON con `verdict` ALLOW o WARN; texto libre o JSON sin veredicto ya no omite el clasificador local. Si faltan `sovereignty-classify.sh` o `sovereignty-decide.sh` (o no son ejecutables) y el contenido supera 50 caracteres, el gate bloquea con `classifier_unavailable` en vez de continuar.
