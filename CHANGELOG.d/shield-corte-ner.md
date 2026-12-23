---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield revisa el contenido entero antes de dar permiso. Antes solo miraba los primeros 20 000 caracteres (y los 20 primeros bloques en base64), así que una credencial o un nombre colocados detrás pasaban.
- El daemon NER ya no responde «limpio» cuando no ha podido analizar el texto en español o en inglés: responde `UNKNOWN`, y `shield-ner-hook.sh` lo bloquea. Para que pueda responder «limpio» hace falta tener instalado el modelo `en_core_web_md`.
- El daemon que se usa a diario (`savia-shield-daemon.py`) tampoco responde «limpio» si el análisis de nombres falla o se corta a mitad: bloquea la escritura con la marca `NER_INCOMPLETE`, y esa marca no se rebaja ni en carpetas privadas ni en ficheros de código. Consecuencia: si el análisis en inglés falla siempre (por ejemplo, sin `en_core_web_md`), se bloquean todas las escrituras de 10 o más caracteres a ficheros públicos hasta instalar el modelo. Sin Presidio instalado no cambia nada: esa capa no se ejecuta.
- El cruce con un fichero ya existente lee hasta 10 millones de caracteres, no 10 000.
