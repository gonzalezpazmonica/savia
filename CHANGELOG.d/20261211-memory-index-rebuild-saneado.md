---
version_bump: patch
section: Fixed
---

### Fixed

- `memory-index-rebuild.sh` sanea título, tipo y clave al reconstruir MEMORY.md desde el JSONL, igual que `_update_memory_index`: un U+0085, U+2028/2029 o un retorno de carro ya no llegan al índice que se carga en el arranque. El saneamiento vive ahora en una sola función (`scripts/memory-index-sanitize.sh`) que usan ambos caminos. Los demás scripts que tocan MEMORY.md (`memory-hygiene.sh`, `memory-consolidate.py`) solo reordenan líneas ya existentes y no escriben títulos.
