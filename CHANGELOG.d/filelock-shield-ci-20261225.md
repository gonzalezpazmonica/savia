### Changed

- Savia Shield exige Python 3.11 o superior (antes el lock admitía 3.10).
  `shield-presidio.lock.txt` se regenera con `--python-version 3.11`: `filelock`
  queda en 4.3.1 y desaparecen las ramas para 3.10. Con un Python anterior,
  `savia-shield-setup.sh` para antes de instalar nada y dice qué hacer (SE-466, SE-442).
- `pip-audit.lock.txt` de la CI sube `filelock` de 4.2.4 a 4.7.0.
- La línea base OSV retira la excepción de `filelock`, que ya no tiene aviso que cubrir.

### Fixed

- El instalador de Shield ya no da Presidio por instalado cuando `pip` falla, instala
  con el mismo intérprete cuya versión comprueba (`python3 -m pip`) y marca como error
  un fallo al descargar el modelo español de spaCy.
- El instalador de Shield sale con código 1 cuando termina con errores; antes salía con 0.
