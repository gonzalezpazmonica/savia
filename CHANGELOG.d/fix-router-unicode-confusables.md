---
version_bump: patch
section: Fixed
---

### Fixed

- Clasificador de modo del router: los confusables Unicode (cirílico/griego/ancho completo) en una señal de acción ya no dan `mode1`; se normaliza (NFKC + esqueleto ASCII) y las palabras con mezcla de alfabetos fallan cerrado a `mode2` (auditoría Codex P1). Cubre también mayúsculas cirílicas/griegas, diacríticos y cualquier marca combinante (categorías Unicode M*, eliminadas por clase y no por rango) dentro de una señal de acción, y caracteres invisibles (ZWJ, ZWSP, guion blando) que parten la palabra. Efecto lateral: el texto en ancho completo («ｓｈｏｗ status») ahora se normaliza y se lee como `show` (mode1) en vez de caer en el mode2 por defecto.

- Clasificador de modo del router: el esqueleto de confusables sustituye la lista parcial por la tabla oficial UTS #39 (`confusables.txt`, Unicode 16.0.0, Unicode License v3), versionada en `scripts/data/unicode-confusables/` con URL de origen y SHA-256 en `confusables.meta.json`. Carga determinista y sin red; si falta o su hash no coincide, las palabras no latinas fallan cerrado a `mode2`. Cierra huecos como г cirílica, ӏ (palochka) y ɡ latina; se conservan como complemento las 11 equivalencias de la lista anterior que la tabla no reproduce. Regeneración manual (no en CI): `python3 -I scripts/regen-unicode-confusables.py`.
