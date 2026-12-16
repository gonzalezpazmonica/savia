---
version_bump: patch
section: Fixed
---

### Fixed

- Las herramientas de coste ya no dan por bueno un error: `acceptance-cost.sh` devuelve el fallo del agregador, `token-meter.py` rechaza una superficie inválida o un fichero pedido que no existe, `token-estimator.sh` falla si no puede leer el fichero y `dag-gate-cost-checker.sh` rechaza un YAML no vacío sin ninguna sección reconocida. El agregador de coste marca las fuentes ausentes y las filas descartadas, y distingue «sin datos» de «coste cero».
