---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield revisa el contenido entero antes de dar permiso. Antes solo miraba los primeros 20 000 caracteres (y los 20 primeros bloques en base64), así que una credencial o un nombre colocados detrás pasaban.
- El daemon NER ya no responde «limpio» cuando no ha podido analizar el texto en español o en inglés: responde `UNKNOWN`, y `shield-ner-hook.sh` lo bloquea. Para que pueda responder «limpio» hace falta tener instalado el modelo `en_core_web_md`.
- El daemon que se usa a diario (`savia-shield-daemon.py`) tampoco responde «limpio» si el análisis de nombres falla o se corta a mitad: bloquea la escritura con la marca `NER_INCOMPLETE`, y esa marca no se rebaja ni en carpetas privadas ni en ficheros de código. Consecuencia: si el análisis en inglés falla siempre (por ejemplo, sin `en_core_web_md`), se bloquean todas las escrituras de 10 o más caracteres a ficheros públicos hasta instalar el modelo. Sin Presidio instalado no cambia nada: esa capa no se ejecuta.
- `shield-ner-hook.sh` revisa el contenido entero (antes, 5000 caracteres) y bloquea si un daemon vivo no responde, incluidas las peticiones de más de 1 MiB.
- El clasificador ya no pierde un secreto detectado cuando detrás quedan más de 64 KiB de texto.
- El instalador (`savia-shield-setup.sh`) descarga el modelo inglés `en_core_web_md`.
- El respaldo del control ya no pierde una credencial cuando el contenido es grande: antes, una clave seguida de mucho texto podía pasar.
- El control bloquea si el clasificador no termina antes de que venza el plazo del propio control. Límite: ese tope solo cubre al clasificador y necesita el `timeout` de GNU; sin él no hay tope, y si los demás pasos agotan el plazo, la escritura sigue.
- El cruce con un fichero ya existente lee hasta 10 millones de caracteres, no 10 000.
- El control registrado (`data-sovereignty-gate.sh`) envía la petición al daemon por la entrada estándar. Antes, por encima de 131 072 bytes no llegaba a consultarlo y un nombre pasaba.
- Límite: el daemon rechaza las peticiones de más de 1 MiB (1 048 576 bytes, contando el JSON entero). Se revisan con el respaldo sin NER.
- Límite: si el análisis tarda más de 10 segundos, el control deja de esperar y aplica el respaldo sin NER, así que un análisis sin terminar no bloquea por sí mismo. El daemon atiende las peticiones de una en una: mientras está ocupado, las demás pueden acabar igual.
- El respaldo no detecta nombres y no equivale a la revisión del daemon, menos aún con contenidos grandes.
