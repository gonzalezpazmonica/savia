---
version_bump: patch
section: Fixed
---

### Fixed

- Hooks de configuración y cambio de directorio: el snapshot de ficheros de configuración ya no ejecuta el script del proyecto abierto, sino siempre el del repositorio instalado (también en la versión OpenCode). El estado de «proyecto activo» vive en un directorio privado y se escribe sin seguir enlaces simbólicos. El registro de cambios de configuración se escribe como JSON válido (una ruta con saltos de línea ya no puede falsificar entradas). Sin `jq`, el aviso de mapas obsoletos se marca igualmente y la degradación queda registrada.
