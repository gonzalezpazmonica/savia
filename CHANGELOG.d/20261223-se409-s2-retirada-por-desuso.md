### Fixed

- `scripts/usage-report.py` comparaba rutas del registry con nombres de skill y daba todas por no usadas.
- `/skill-rank` puntúa solo las anotaciones con resultado; las del hook no lo traen y lo habrían roto.
- El informe falla con error si no hay registry o no trae skills (antes daba 0) y lee las anotaciones de `skill-feedback-log.sh`.

### Added

- SE-409 S2: candidatas a DEPRECATED por 90 días sin uso. Solo propone; sin 90 días de registro, o con más de 14 días seguidos sin anotar, no hay candidatas, y las skills nuevas o de antigüedad desconocida quedan fuera.
- SE-409 S2: `live-progress-hook.sh` anota cada uso de una skill en `data/` (local, no versionado), con cerrojo (si no lo consigue en 2 s, anota sin él) y sin interrumpir la herramienta si falla. `/hub-audit` muestra las candidatas; decide la persona.
