---
version_bump: patch
section: Fixed
---

### Fixed

- El clasificador de soberanía valida `OLLAMA_TIMEOUT` (entero de 1 a 600 segundos). Con otro valor no consulta al modelo y sale sin veredicto, y los controles bloquean; lo que se detecta sin modelo se sigue clasificando igual.
