---
version_bump: patch
section: Fixed
---

### Fixed

- Barrido de interpolación de entrada externa en órdenes (informe en docs/evidence/barridos/20261127-barrido-interpolacion.md). Siete scripts dejan de ejecutar texto ajeno: savia-voice-chunk (texto a leer y numéricos), probe-devops (config de Azure DevOps), parallel-specs-orchestrator (id de spec), poc-verify (ruta del PoC), glm-verify (digest del manifiesto), release-backfill (nombre del tag) y el agregado del tribunal de recomendaciones (un nombre de juez convertía VETO en PASS). Cada arreglo lleva un test bats con centinela que falla antes y pasa después.
