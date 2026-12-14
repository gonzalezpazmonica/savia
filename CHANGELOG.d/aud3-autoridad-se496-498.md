---
version_bump: patch
section: Fixed
---

### Fixed

- Plano de control (SE-498): el bucle nocturno ya no ejecuta una tarea si la revocación llega mientras se prepara su lanzamiento; la tarea espera en una puerta hasta que su PID queda registrado y el plano confirma que sigue permitido. Sin registro verificable no se lanza.
- El adaptador del bucle nocturno solo acusa «parado» cuando la tarea ha terminado de verdad; con el inventario ilegible o una tarea que ignora TERM informa de propagación incompleta.
- Una copia válida pero antigua de `state.json` ya no hace perder el modo revocado: si va por detrás del diario o la marca, el plano deniega (`STALE_STATE`) hasta que una orden la aparta y la rehace.
- Un acuse de una parada anterior ya no tapa el fallo de una parada renovada con la misma época y modo: el acuse lleva el `stop_seq` de la orden.
- Sombra SE-343: un `operator-grant.sh` que sale con 126, 127 o por señal cuenta como pasada incompleta, no como «grant no vigente».
- Pruebas: las negativas del bucle nocturno ahora exigen ejecución positiva y comprueban el resultado de cada orden.
