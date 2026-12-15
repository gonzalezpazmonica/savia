---
version_bump: patch
section: Fixed
---

### Fixed

- `ast-quality-gate.sh` (auditoría externa de Codex, P1): con `files_analyzed: 0` y una capa sana que devolvía resultados vacíos el veredicto era PASS (exit 0). Ahora cero ficheros analizados da `UNVERIFIED` (exit 3), el mismo veredicto que ya se usa cuando ninguna capa corre. Con al menos un fichero y capas sanas sigue PASS, y el PASS con cobertura parcial y aviso no cambia.
- `ast-quality-gate.sh` (P2): el contador de ficheros usaba `find | wc -l`, que contaba como dos un nombre con salto de línea. Ahora cuenta rutas con separador NUL (`find -print0`).
