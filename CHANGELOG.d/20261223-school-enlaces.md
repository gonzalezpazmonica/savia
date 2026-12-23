### Fixed

- Savia School ya no sigue enlaces simbólicos dentro de la carpeta de la escuela. Antes, un enlace en la carpeta de un alumno o en la de sus evaluaciones desviaba fuera la matrícula, los proyectos, las entregas y las notas, y el borrado RGPD podía eliminar ficheros ajenos a la escuela. Ahora la orden termina con error sin escribir ni borrar nada. El progreso, la exportación, el consentimiento y el descifrado aplican la misma comprobación.
- Que la propia carpeta de la escuela sea un enlace sigue siendo válido.
- Límite conocido: si alguien sustituye una carpeta por un enlace justo entre la comprobación y la escritura, no se detecta. Tampoco cambia cómo se identifica al docente (variable `USER`), que queda pendiente de decisión.
