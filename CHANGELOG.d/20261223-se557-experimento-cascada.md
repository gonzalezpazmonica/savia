---
version_bump: minor
section: Added
---

SE-557, slice P2: `scripts/csc-cascada.py`, experimento prerregistrado de cascada de modelos sobre las mismas trazas y libros que `csc-cadenas.py`.

- Por tipo de tarea y modelo autor: probabilidad de aprobación a la primera, coste de la ruta barata, coste de escalar, coste esperado de la cascada e intervalo por remuestreo de cadenas.
- Sin prerregistro fechado no calcula. Por debajo del mínimo de casos, sin escalados o sin un modelo distinto en el escalado, el resultado es «inconcluyente».
- Un primer HOLD sin trabajo posterior deja b desconocido, nunca 0; el trabajo posterior a un APPROVE inicial se cuenta aparte por celda; la salida dice cuántos escalados cambiaron de modelo.
- Solo lectura: no cambia enrutado ni gates.
