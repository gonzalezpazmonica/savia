---
version_bump: patch
section: Security
---

### Security

- SE-466 S2 (memoria): `torch` sube de 2.8.0 a 2.13.0 (Linux y Windows) y a 2.11.0 (macOS, para no exigir macOS 14) en `scripts/requirements-memory.in` y su lock. En macOS `torch` 2.11.0 limita `setuptools` a 81.0.0, con un aviso moderado y uno bajo. El lock de memoria queda sin avisos altos ni críticos de OSV y la línea base encoge de 19 a 15 excepciones: salen GHSA-63cw-57p8-fm3p, CVE-2025-55551, CVE-2025-55552 y CVE-2026-4538. `tests/test-se466-memory-torch-floor.bats` impide volver atrás.
- Quien ya tenga el stack de memoria instalado lo actualiza con `bash scripts/install-memory-deps.sh`.
