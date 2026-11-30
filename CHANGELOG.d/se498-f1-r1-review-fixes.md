---
version_bump: patch
section: Fixed
---

### Fixed

- SE-498 F1 (bucle nocturno), correcciones de la revisión: la diferencia entre «pausa» y «revocación» se decide ya por el modo que devuelve el plano de control y no por si el motivo de la parada contiene la palabra «REVOKED». Antes, una pausa con un motivo como «como el REVOKED de ayer» hacía que el bucle matase la tarea en curso y que `savia-control.py status` viera una discrepancia. El adaptador solo corta una tarea si su PID y su hora de arranque coinciden con lo que publicó el bucle, así que un PID antiguo que haya reutilizado otro `timeout` no recibe la señal. Un bucle parado por el plano sale ahora con código 6 y anota `LOOP_END … halted=1`, distinto del 0 de un bucle que termina bien. Los tests de SE-226 se ejecutan sobre una copia con su propio plano de control y exigen que la tarea se ejecute de verdad.
- Tarea cortada por una revocación: queda como `in_progress` y el bucle no la relanza al reanudar, porque su efecto es incierto. El audit del sprint la señala con `TASK_INTERRUPTED task_id=N`. Para recuperarla, comprueba primero qué llegó a hacer y, si hay que repetirla, lánzala en un sprint nuevo con un fichero de tareas que solo la contenga: `bash scripts/overnight-sprint-loop.sh --sprint-id <sprint>-retry --tasks <fichero-con-esa-tarea>.json`.
