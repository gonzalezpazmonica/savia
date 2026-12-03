---
version_bump: minor
section: Added
---

### Added

- Concesión diaria de lectura de una cúpula N2 (SE-436 S5b): `scripts/dome-grant.sh <cúpula> [horas]` crea un fichero local que caduca como mucho a las 16 h y nunca pasada la medianoche, y el guard de cúpulas (Python y puerto TS) deja de preguntar por cada lectura de esa cúpula. Solo lectura y solo N2: escribir sigue preguntando y N3 o superior sigue denegado. El directorio de concesiones y el guion están protegidos por el propio guard: crearlas pregunta a la persona (y se deniega en ejecución autónoma), de modo que el motor no puede concederse nada a sí mismo. Tests en `tests/python/test_dome_grant.py`, `tests/hooks/test-dome-grant.bats` y la tabla compartida de casos.
