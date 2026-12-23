---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Shield: la detección de correos residuales del enmascarado (`EMAIL_RE` en `savia-shield-daemon.py`) era cuadrática sobre cadenas largas sin `@` (alerta CodeQL `py/polynomial-redos`). Ahora es lineal y detecta exactamente lo mismo; tests con entrada adversaria y equivalencia con la expresión anterior.
