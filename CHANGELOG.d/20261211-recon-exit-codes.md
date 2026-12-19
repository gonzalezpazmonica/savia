---
version_bump: patch
section: Fixed
---

### Fixed

- `network-recon.sh`, `dynamic-web-security-test.sh` y `attack-surface-map.sh` terminaban con rc 0 e informe de aspecto correcto aunque una herramienta seleccionada fallara (`|| true`, rc ignorado) o faltara (`SKIP`). Ahora cada herramienta conserva su estado (`ok|failed|missing|skipped`), el informe JSON lleva `status` (`complete|incomplete`) y `tool_status`, y el script sale con rc 1 si falla o falta una requerida. P1 de la auditoría de Codex sobre bc04e00 (solo códigos de salida; el modelo de autorización no cambia).
