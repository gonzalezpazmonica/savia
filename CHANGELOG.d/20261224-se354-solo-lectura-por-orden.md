---
version_bump: patch
section: Fixed
---

### Fixed

- Modo de solo lectura (SE-354): la exención de consulta alcanzaba a toda la línea. Ahora cada orden se juzga por separado y lo que no se puede analizar se bloquea con su motivo. Las consultas compuestas siguen pasando y el modo `full` no cambia.
- En un shell (`bash -c …`) o un envoltorio (`sudo`, `env`, `timeout`…) una opción que no se reconoce también bloquea. Una redirección dentro de `[[ … ]]` cuenta como escritura.
- El catálogo de órdenes que se consideran de modificación no se amplía: `find -delete`, `trap` o `busybox rm` siguen sin detectarse.
- El análisis de órdenes muy largas deja de crecer con el cuadrado de su tamaño.
