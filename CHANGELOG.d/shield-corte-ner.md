---
version_bump: patch
section: Fixed
---

### Fixed

- El daemon del Shield revisa el contenido entero antes de dar permiso. Antes solo miraba los primeros 20 000 caracteres (y los 20 primeros bloques en base64), así que una credencial o un nombre colocados detrás pasaban.
- El daemon NER ya no responde «limpio» cuando no ha podido analizar el texto en español o en inglés: responde `UNKNOWN`, y `shield-ner-hook.sh` lo bloquea. Para que pueda responder «limpio» hace falta tener instalado el modelo `en_core_web_md`.
