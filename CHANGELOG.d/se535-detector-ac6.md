---
version_bump: patch
section: Fixed
---

### Fixed

- SE-535 (AC-6): el detector de skills externas no veía el instalador que motivó la spec, porque la URL y la carpeta destino iban en variables. Ahora resuelve las variables asignadas en el mismo fichero, reconoce variables de skills sin asignar y, en un guion que enlaza skills, exige commit fijado a todos sus clones. Mira además la línea sin expandir, para no perder el nombre de la variable cuando su valor es opaco. Límites declarados en la cabecera de la suite.
