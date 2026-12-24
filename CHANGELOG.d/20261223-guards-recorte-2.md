---
version_bump: patch
section: Fixed
---

### Fixed

- El control de escritura en memoria inspecciona el texto entero: el fichero completo (antes, 4 KiB) y el texto nuevo de un Edit, que no miraba.
- El control de soberanía de datos clasifica el contenido entero, en bash y en OpenCode (antes, 20 000 caracteres). El clasificador lo recorre por tramos y, si el modelo local no puede leer uno entero (texto denso), lo parte; si ni así, no hay veredicto y se bloquea.
- Un tramo que agota el tiempo del modelo, al que no responde o al que contesta con un error ya no cuenta como «dudoso»: el clasificador sale sin veredicto y se bloquea.
- Si el texto no se puede inspeccionar en el plazo del control, se bloquea con un mensaje claro. Con prosa y un modelo local en una máquina cargada, esto ocurre entre 30 000 y 60 000 caracteres; con texto denso puede bloquear antes, con 20 000.
- Si el modelo local no dice cuántos tokens leyó de un tramo (sin el dato, o no es un entero mayor que cero), el texto no puede salir como público ni como «dudoso»: se bloquea. Un resultado confidencial se mantiene.
- Límite: si el modelo local contesta, pero sin etiqueta reconocible (vacío, texto suelto u objeto sin ella), el texto sigue contando como «dudoso», que en destino público avisa y no bloquea. Ya era así antes.
- Cambia un caso que las pruebas daban por permitido: 1 MB de texto limpio sigue pasando sin modelo local, pero con un modelo en marcha no cabe en el plazo y se bloquea.
- Si falta el detector de la memoria, la escritura en memoria se bloquea, también en modo aviso (antes, pasaba).
- Una entrada que no llega entera a tiempo, o un detector que falla o no da un veredicto legible, bloquean.
- El corte por plazo del propio control y la entrada incompleta quedan en el registro de auditoría; si el corte llega mientras se clasifica, el mensaje lo dice.
