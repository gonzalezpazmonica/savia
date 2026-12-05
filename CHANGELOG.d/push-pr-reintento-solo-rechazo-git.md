---
version_bump: patch
section: Security
---

### Security

- `scripts/push-pr.sh` solo reintenta con `--force-with-lease` si el propio git escribe una línea `! [rejected] … (non-fast-forward)` o `(fetch first)`. Antes bastaba con que esas palabras aparecieran en cualquier parte de la salida, también en las líneas `remote:` que redacta el servidor, así que un rechazo por política podía acabar en un push forzado (review-1662 P2-2).
- Auditoría de mutación de #1662 (`docs/evidence/mutacion/20261129-pr1662.md`): cuatro tests nuevos matan los tres mutantes que sobrevivían. Son el `return 0` del reintento, el push sin `2>&1` y la llamada con `|| true`. El cuarto mata la regresión del P2-2. Resultado: 15/15 mutantes muertos.
