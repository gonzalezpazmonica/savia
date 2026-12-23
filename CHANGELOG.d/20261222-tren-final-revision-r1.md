### Fixed

- El registro de sesiones descartadas sigue siendo JSON válido aunque el motivo lleve barras invertidas o saltos de línea y falle el escritor principal.
- El reparto de pruebas en sombra funciona aunque la ruta del repositorio lleve `#`.
- El guardado de salidas largas ya no cambia permisos por ruta: los fija sobre el directorio que tiene abierto.
- La lista base del lint de datos en programas vuelve a cuadrar con el código unido de las cuatro ramas.
- El guard de inyección no bloquea una ruta de contexto que no existe (decisión de la operadora, 2026-12-22). Lo que existe y no se puede leer, un enlace roto o un fichero que desaparece tras seleccionarlo siguen bloqueando, igual en bash y en TypeScript.
