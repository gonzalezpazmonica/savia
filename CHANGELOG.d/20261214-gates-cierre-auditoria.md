---
bump: patch
section: Fixed
---

- El control «sin desarrollo nuevo en una rama con PR abierta» ahora se ejecuta de verdad: lo llama el pre-commit versionado (`.githooks/pre-commit`) y el instalador clásico, con un test que hace una confirmación real. Antes figuraba como activo pero nada lo invocaba.
- Ese control ya no confunde un arreglo de la propia PR con desarrollo nuevo: solo cuentan los ficheros añadidos, y un directorio que ya existe en la rama no es nuevo.
- El filtro del resumen de PR solo acepta un booleano como veredicto; «"false"», un número o la ausencia de la clave se tratan como ambiguos y no como aprobación.
- El DoD de parada registra la severidad efectiva (aviso o bloqueo) y reconoce más formas de «8/8 tests» sin referencia.
- El gate de calidad de parada solo mira líneas añadidas: retirar un secreto ya no cuenta como introducirlo.
