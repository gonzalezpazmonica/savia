---
version_bump: patch
section: Fixed
---

### Fixed

- Dependency Audit bloqueaba todas las PR por GHSA-wp8c-jm64-5g84 (high) en `parse5@8.0.1`, que arrastra `jsdom` (desarrollo) en Sonora. El lockfile pnpm sube a `parse5@8.1.1`, y con él `entities` 8.0.0 a 9.0.0, que parse5 exige. Sin excepción nueva ni override permanente.
- Dependency Audit bloqueaba por GHSA-p9cj-vqc4-6qf6 (high) en `transformers` anterior a 5.25.0. Corregidos dos de los tres lockfiles:
  - `scripts/requirements-memory.lock.txt`: `transformers` 5.20.2 a 5.25.0. Lo exigen `huggingface-hub` 2.2.0 a 2.4.0 y las dependencias nuevas `kernels` 0.19.3 y `tomlkit` 0.15.3.
  - `savia-vaults/workers/files`: `transformers` 5.17.0 a 5.25.0. Lo exigen `huggingface-hub` 1.33.0 a 2.4.0 (con `httpx2`, `httpcore2` y `truststore`), `tokenizers` 0.23.2 a 0.23.3 (la 0.23.2 limita hub a `<2`), `docling` y `docling-slim` 2.142.0 a 2.143.1 (primera que admite hub 2.x), y `kernels` y `tomlkit` nuevos.
- Pendiente: `savia-sonora/app/uv.lock` sigue en `transformers` 5.24.1 y el gate sigue bloqueando por él. `transformers` 5.25.0 exige `huggingface-hub>=2.4.0` y `pyproject.toml` lo fija a `<2` por `faster-whisper` y la caché de Whisper (SE-537).
