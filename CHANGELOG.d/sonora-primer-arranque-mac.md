---
version_bump: minor
section: Added
---

### Added

- Sonora: `projects/savia-sonora/scripts/primer-arranque-mac.sh`, comprobación de primer arranque en Mac con Apple Silicon en una sola orden. Siete pasos con OK, FALTA o FALLO y qué hacer (macOS y chip, Python 3.12 + `uv sync --frozen`, CLI de Claude con los flags medidos en SE-537 S0, permisos de micrófono, Accesibilidad y Monitorización de entrada, audio con tono y grabación opcionales que no tocan el disco, arranque de la app con `HF_HUB_OFFLINE=1` y caché fría). Informe saneado en `~/sonora-primer-arranque.txt`. Tests BATS en Linux con los comandos de macOS simulados.
