---
version_bump: patch
section: Fixed
---

### Fixed

- Clasificador de modo del router: los confusables Unicode (cirílico/griego/ancho completo) en una señal de acción ya no dan `mode1`; se normaliza (NFKC + esqueleto ASCII) y las palabras con mezcla de alfabetos fallan cerrado a `mode2` (auditoría Codex P1).
