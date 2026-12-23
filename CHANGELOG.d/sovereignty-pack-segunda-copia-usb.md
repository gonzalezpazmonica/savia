---
version_bump: patch
section: Fixed
---

### Fixed

- `sovereignty-pack`: `copy_to_usb` rechazaba toda segunda copia sobre el mismo USB porque el workspace clonado lleva symlinks versionados (`skills`, `.opencode/*`). Ahora solo rechaza symlinks que resuelven fuera de `SAVIA-USB` y copia con `--remove-destination`. Kokoro (sin `model.bin`) exige `huggingface-cli` con mensaje explícito en vez de fallar en el fallback curl.
