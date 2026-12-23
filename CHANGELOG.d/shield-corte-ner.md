---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield revisa el contenido entero antes de dar permiso. Antes solo miraba los primeros 20 000 caracteres (y los 20 primeros bloques en base64), así que una credencial o un nombre colocados detrás pasaban.
- El daemon NER ya no responde «limpio» cuando no ha podido analizar el texto en español o en inglés: responde `UNKNOWN`, y `shield-ner-hook.sh` lo bloquea. Para que pueda responder «limpio» hace falta tener instalado el modelo `en_core_web_md`.
- El daemon que se usa a diario (`savia-shield-daemon.py`) tampoco responde «limpio» si el análisis de nombres falla o se corta a mitad: bloquea la escritura con la marca `NER_INCOMPLETE`, que no se rebaja ni en carpetas privadas ni en ficheros de código. El mensaje dice que falló el analizador, no que haya un hallazgo.
- Con Presidio instalado y sin el modelo `en_core_web_md`, las escrituras de 10 o más caracteres a destinos públicos se bloquean, y el mensaje dice cómo instalarlo. En los destinos privados se permite lo mismo que antes. Sin Presidio instalado no cambia nada: esa capa no se ejecuta.
- Con el daemon en marcha, si el análisis pasa de 10 segundos o la petición supera 1 MiB (1 048 576 bytes, contando el JSON entero), el control bloquea las escrituras a destinos públicos y pide partir el fichero. Antes las daba por buenas sin revisar los nombres. En los destinos privados no cambia nada.
- El modelo inglés ya no bloquea por sí solo un texto español: sus hallazgos de nombre sobre español quedan en aviso (tomaba frases corrientes, como «otro momento», por personas). El modelo español, las credenciales y el glosario bloquean igual. Consecuencia: un nombre que solo reconozca el modelo inglés, dentro de texto español, no bloquea.
- Límite: el idioma se decide por artículos y preposiciones. Una escritura corta sin ellos (un título o una línea suelta) sigue bloqueando aunque sea española.
- Límite: el modelo español también toma palabras corrientes por nombres, sobre todo en documentos largos y con formato. Eso no cambia aquí.
- El enmascarado (`/mask`) ya no declara seguro un texto cuyos nombres no se han podido analizar: responde `safe: false` y `verified: false`.
- Cuando el daemon no responde a tiempo, el mensaje lo dice; ya no afirma que el fichero sea demasiado grande.
- `shield-ner-hook.sh` revisa el contenido entero (antes, 5000 caracteres) y bloquea si un daemon vivo no responde, incluidas las peticiones de más de 1 MiB.
- El clasificador ya no pierde un secreto detectado cuando detrás quedan más de 64 KiB de texto.
- El instalador (`savia-shield-setup.sh`) descarga el modelo inglés `en_core_web_md`.
- El respaldo del control ya no pierde una credencial cuando el contenido es grande: antes, una clave seguida de mucho texto podía pasar.
- El control bloquea si el clasificador no termina antes de que venza el plazo del propio control. Límite: ese tope solo cubre al clasificador y necesita el `timeout` de GNU; sin él no hay tope, y si los demás pasos agotan el plazo, la escritura sigue.
- El cruce con un fichero ya existente lee hasta 10 millones de caracteres, no 10 000.
- El control registrado (`data-sovereignty-gate.sh`) envía la petición al daemon por la entrada estándar. Antes, por encima de 131 072 bytes no llegaba a consultarlo y un nombre pasaba.
- Límite: el daemon atiende las peticiones de una en una. Si está ocupado y no contesta a la comprobación previa en 2 segundos, se aplica el respaldo sin NER.
- El respaldo no detecta nombres y no equivale a la revisión del daemon, menos aún con contenidos grandes.
- Límite: la prueba con los modelos reales no corre en CI, que no los instala. Se lanza a mano con `tests/python/shield_corte_ner_cases.py lang_real_models`.
