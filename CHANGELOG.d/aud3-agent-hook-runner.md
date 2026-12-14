---
version_bump: patch
section: Fixed
---

### Fixed

- Puerta de hooks con agente (`agent-hook-runner.sh`): ahora cualquier fallo de la CLI (código de salida distinto de cero, respuesta vacía, texto sin JSON o decisión desconocida) aplica la política de fallo, así que en modo estricto deniega en vez de permitir. El prompt incluye las instrucciones del agente pedido y un «allow» solo vale si la respuesta confirma ese mismo agente. También valida los argumentos y el evento, escribe el registro como JSONL válido (y deniega en modo estricto si no puede escribirlo) y reconoce las dos grafías de la variable de modo estricto.
- `agent-tick.sh` devuelve error si no puede guardar su estado y serializa el tick pesado para que dos ejecuciones simultáneas no autoricen ambas.
- `agent-wait-idle.sh` ya no declara «idle» a un proceso que escribe por una tubería o por un log enlazado; si no puede observar la actividad, el resultado es indeterminado (timeout). Valida los intervalos y la pausa no excede el límite global.
- `agent-frontmatter-update.py` analiza el YAML de verdad: ya no duplica `permission.task`, es idempotente, asigna delegaciones solo a los orquestadores por nombre (un juez que menciona a su orquestador ya no recibe lista) y rechaza enlaces simbólicos del catálogo.
