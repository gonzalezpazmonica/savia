---
version_bump: patch
section: Fixed
---

### Fixed

- El control de escritura en memoria inspecciona el texto entero: el fichero completo (antes, 4 KiB) y el texto nuevo de un Edit, que no miraba.
- El control de soberanía de datos clasifica el contenido entero, en bash y en OpenCode (antes, 20 000 caracteres). El clasificador lo recorre por tramos y, si el modelo local no puede leer uno entero (texto denso), lo parte; si ni así, no hay veredicto y se bloquea.
- Un tramo que agota el tiempo del modelo, o al que no responde, ya no cuenta como «dudoso»: el clasificador sale sin veredicto y se bloquea.
- Si el texto no se puede inspeccionar en el plazo del control, se bloquea con un mensaje claro. Con un modelo local en una máquina cargada, esto ocurre entre 30 000 y 60 000 caracteres.
- Una entrada que no llega entera a tiempo, o un detector que falla, bloquean.
