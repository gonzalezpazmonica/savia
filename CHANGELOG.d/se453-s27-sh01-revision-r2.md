---
version_bump: patch
section: Fixed
---

### Fixed

- SH01 (`data-sovereignty-gate.sh`): los namespaces `Microsoft|Azure.*.AI` y `*.App` (p. ej. `Microsoft.Extensions.AI`, `Microsoft.AspNetCore.App`) ya no se confunden con un nombre de organización con sufijo TLD; `Amazon.COM` y `Azure.io` siguen bloqueados. Parche del hook aparte (ruta protegida).
- Comparador de la sombra de bats: los runs elegidos por id deben acreditar el SHA solicitado (por `head_sha` o por el mensaje del merge de checkout); que los dos logs coincidan entre sí ya no basta.
