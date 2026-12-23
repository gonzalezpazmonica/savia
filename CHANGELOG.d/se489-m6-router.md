---
version_bump: minor
section: Added
---

### Added

- SE-489 M6: router determinista y opt-in (`route: "M6"` en `vault_rag` y `rag eval`). Elige entre M0, M1, M3 y M5 por señales de la petición y de los candidatos y registra el motivo en la traza. No enruta a M4 hasta medirla (su informe lo desaconseja; decisión pendiente). Sus umbrales no están medidos sobre el banco.
