---
version_bump: patch
section: Fixed
---

### Fixed

- Cúpula savia-docs: llevaba 120 días atrasada porque la sincronización del 14 de noviembre se quedó en una rama sin fusionar (la cúpula no tiene remoto, así que esa rama no tenía PR posible). Ahora hay una plantilla de temporizador diario (`projects/savia-vaults/deploy/savia-docs-sync.{service,timer}`) que cada persona instala en su máquina siguiendo `docs/rag.md`. `index-docs.sh` admite `--ref` para leer de la rama principal y no del HEAD de la copia de trabajo, y el arranque de Savia avisa con una línea cuando la cúpula va atrasada (parche del hook de arranque, lo aplica la orquestadora). La comprobación de frescura mide ahora contra la rama principal y recomienda la misma orden que el temporizador (`--ref main`), de modo que seguir el aviso desde una rama de trabajo no lleva el borrador a la cúpula; y `--ref` (o `--path`, `--max-hours`) sin valor da un error en vez de dejar el script colgado.
