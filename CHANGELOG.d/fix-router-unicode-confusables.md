---
version_bump: patch
section: Fixed
---

### Fixed

- Clasificador de modo del router: los confusables Unicode (cirílico/griego/ancho completo) en una señal de acción ya no dan `mode1`; se normaliza (NFKC + esqueleto ASCII) y las palabras con mezcla de alfabetos fallan cerrado a `mode2` (auditoría Codex P1). Cubre también mayúsculas cirílicas/griegas, diacríticos y cualquier marca combinante (categorías Unicode M*, eliminadas por clase y no por rango) dentro de una señal de acción, y caracteres invisibles (ZWJ, ZWSP, guion blando) que parten la palabra. Efecto lateral: el texto en ancho completo («ｓｈｏｗ status») ahora se normaliza y se lee como `show` (mode1) en vez de caer en el mode2 por defecto.
