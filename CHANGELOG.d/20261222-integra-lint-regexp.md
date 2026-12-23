### Fixed

- El lint de expresiones regulares dinámicas vuelve a pasar: dos patrones de la guarda de `git` pasan a literales idénticos y los demás quedan en la lista base, cada uno con el origen del patrón explicado.
- Las pruebas de borrador inexistente, roto o que no es un objeto comprueban ahora el motivo del rechazo, no solo el código de salida.
