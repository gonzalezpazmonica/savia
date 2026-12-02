---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/agent-journal.sh`: la entrada del diario se arma con un programa Python constante y los datos por argv. Un actor, destino, resultado o meta con comillas o triple comilla ya no ejecuta código ni falsea el actor; un `--meta` que no es JSON falla con 2 sin escribir nada
- `scripts/memory-prune.sh`: el informe recibe datos por argv y stdin, no dentro del programa. El umbral tiene que ser un decimal en [0,1] y los días un entero no negativo; cualquier otro valor (también vacío, `nan`, `inf` o código) sale con 2 antes de tocar el almacén, en vez de podar de más
