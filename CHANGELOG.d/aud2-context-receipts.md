---
version_bump: patch
section: Fixed
---

### Fixed

- Recibos de contexto: una afirmación con el bloque de recibos vacío ya no cuenta como verificada; cada recibo de fichero exige línea en rango y sha existente.
- Etiqueta de origen del contexto: se resuelven los enlaces simbólicos antes de clasificar, así que un enlace que apunta fuera del repositorio ya no hereda la confianza de la ruta.
- Spec congelada: si la spec existe pero no se puede leer, la comprobación falla cerrada en vez de decir que se puede comprimir.
- El hook de preflight de contexto, con bloqueo activado, pasa a bloquear cuando el estimador no puede evaluar, y también cuando faltan jq o el propio estimador.
- Recibos de contexto: los recibos de tipo test, decision y url también se comprueban (fichero existente bajo la raíz; url con https y fecha de acceso ISO), y un bloque de recibos situado tras un encabezado ya no se atribuye a la afirmación anterior.
- Etiqueta de origen: sin `realpath` usa python3 y, si tampoco hay, clasifica como no fiable en vez de saltarse la resolución de enlaces.
