---
version_bump: minor
section: Added
---

### Added

- SE-498 F1 (bucle nocturno): el bucle de tareas nocturnas obedece ya al «para todo» de Savia. Antes de lanzar cada tarea pregunta al plano de control (`savia-control.py check --executor overnight-loop`) y, si la respuesta no es «adelante» (parada, error del plano o falta `python3`), no lanza nada, lo anota como `LOOP_STOP reason=control_halted` y deja la tarea pendiente. Nuevo adaptador `scripts/control-adapters/overnight-loop.sh` (halt, resume, status): con una pausa la tarea en curso termina y no empieza la siguiente; con una revocación además se corta la tarea en curso, que queda como interrumpida y no como fallida. Nuevo adaptador `scripts/control-adapters/merge-sprint.sh`: una pausa pone el STOP del sprint de fusiones con su propia orden (`merge-sprint.sh stop`), una revocación además retira el grant (`merge-sprint.sh revoke`), y reanudar no levanta ese STOP: avisa de que hace falta un grant nuevo de la operadora. Si las órdenes del sprint fallan, no hay acuse y `status` lo dice. Los tests del bucle de AC-10 se ejecutan ahora sobre una copia en un repo temporal y ya no dependen del estado real del plano de control de la máquina.
