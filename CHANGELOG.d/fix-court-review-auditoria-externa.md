### Corregido

- El tribunal de revisión ya no da por buena una revisión vacía: el agregador de puntuaciones sin informes de jueces sale con error (antes daba PASS), la comprobación de tamaño falla si no puede calcular el diff (antes daba «0 líneas»), la puerta de spec bloquea si falta el estado o es desconocido (antes dejaba fusionar), y el paquete de revisión marca como INCOMPLETO los informes ausentes o ilegibles en vez de afirmar que no hay hallazgos.
