---
version_bump: patch
section: Fixed
---

### Fixed

- Paquete de salida (exit-soberanía), ronda 1 de revisión de la auditoría externa:
  - El volcado del grafo de conocimiento (`04-kg/kg-dump.json` y el `.zst`) ya no se exporta por defecto: contiene datos personales y N3 sin clasificar. Solo con `--include-operational`.
  - El escáner de secretos del generador también mira los ficheros binarios.
  - El verificador de independencia falla cerrado si `find` no puede recorrer el paquete (directorio ilegible).
  - Si el borrado del paquete con secreto falla, el generador ya no afirma que se borró.
  - Tests AUD2-8 a AUD2-11 en `tests/test-se272-s5-exit-portability.bats`.
