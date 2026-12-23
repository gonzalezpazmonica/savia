---
version_bump: patch
section: Security
---

### Security

- SE-466 S2 (memoria): `torch` sube de 2.8.0 a 2.13.0 en todas las plataformas y `setuptools` queda en 84.2.1, en `scripts/requirements-memory.in` y su lock. El lock de memoria queda sin avisos altos ni críticos de OSV (quedan moderados y bajos de `filelock`) y la línea base encoge de 19 a 15 excepciones: salen GHSA-63cw-57p8-fm3p, CVE-2025-55551, CVE-2025-55552 y CVE-2026-4538. En macOS el stack de memoria exige macOS 14 o posterior, como ya ocurría por las wheels de `faiss-cpu` 1.14.2. `tests/test-se466-memory-torch-floor.bats` impide volver atrás.
- Quien ya tenga el stack de memoria instalado lo actualiza con `bash scripts/install-memory-deps.sh`.
