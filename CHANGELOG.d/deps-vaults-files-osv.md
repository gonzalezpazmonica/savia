---
version_bump: patch
section: Security
---

### Security

- savia-vaults, lector de documentos (`workers/files/requirements.lock`): sin avisos altos ni críticos de OSV (de 38 a 0; de 65 avisos a 2, uno moderado y uno bajo de setuptools). Suben pillow 12.3.0 → 13.0.0, docling y docling-slim 2.131.0 → 2.142.0 (primera que admite pillow 13), docling-core 2.99.0 → 2.108.0, docling-ibm-models 4.0.3 → 4.0.5, docling-parse 7.22.1 → 7.28.0, doclang 0.7.3 → 0.10.1, certifi 2026.7.22 → 2026.10.18, filelock 3.32.3 → 4.2.1, setuptools 78.1.0 → 78.1.1 y soupsieve 2.10 → 4.0. Mismo conjunto de paquetes; lock regenerado con `uv pip compile` y hashes.
