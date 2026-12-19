---
version_bump: patch
section: Security
---

### Security

- SE-466 («Actualizar primero»): el `uv.lock` de Savia Sonora (`projects/savia-sonora/app`) queda sin avisos altos ni críticos de OSV (72 → 0; quedan 2 de setuptools, moderado y bajo). Versiones mínimas que corrigen: pillow 13.0.0, aiohttp 3.14.4, anyio 4.14.2, certifi 2026.10.18, cryptography 50.0.0, filelock 4.2.1, fsspec 2026.6.0, más idna 3.15, multidict 6.9.1 y yarl 1.25.1 (moderados y arrastre de aiohttp). Todas transitivas.
- `requires-python` pasa de `>=3.10` a `>=3.11`: pillow 13 y filelock 4.2.1 no admiten 3.10 (sin soporte desde 2026-10) y, con 3.10 en el rango, el lock conservaba una rama con las versiones vulnerables. Test de suelos en `tests/test-sonora-deps-floor.bats`.
