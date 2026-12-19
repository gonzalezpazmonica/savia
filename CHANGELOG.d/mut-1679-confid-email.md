---
version_bump: patch
section: Security
---

### Security

- Auditoría de mutación de #1679 (escáner de confidencialidad, emails frente a versiones de librerías): `tests/test-confidentiality-email-version.bats` pasa de 6 a 10 casos y mata los mutantes que sobrevivían al quitar el ancla final de la exclusión o la opción `-i` (sin el ancla, un email real como `a @ 1.2.js.realcorp.net` (escrito con espacios) quedaba eximido; sin `-i`, `lib @ 1.0.0.JS` se marcaba como email). El escáner no cambia; el informe queda en `docs/evidence/mutacion/20261129-pr1679.md`.
