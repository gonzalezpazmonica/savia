---
version_bump: minor
section: Added
---

### Added

- SE-489 M6: router determinista y opt-in (`route: "M6"` en `vault_rag` y `rag eval`). Elige entre M0, M1, M3, M4 y M5 por señales de la petición y de los candidatos, registra el motivo en la traza y nunca elige M4 sin presupuesto declarado. Sus umbrales no están medidos sobre el banco.
