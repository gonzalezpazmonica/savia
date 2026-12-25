---
version_bump: minor
section: Added
---

SE-511: `bash scripts/context-fixed-measure.sh --first-turn` mide los tokens reales del primer turno de las últimas sesiones de Claude Code (contadores de uso), con mediana, mínimo, máximo y n por modelo, y los desglosa por componente con el resto sin atribuir siempre visible. Cada cifra se marca como medida o estimada; lo que falta sale como «sin dato». No imprime contenido, rutas ni identificadores, y no llama a ningún modelo. El reparto por pieza es orientativo: puede desviarse casi el doble de lo que se ahorra al quitar la pieza. Sobre la memoria externa (`@import` fuera del proyecto) informa por separado de la aprobación actual del import, de las sesiones cuya transcripción prueba que se cargó y de las que no dan dato. `--frontends` la sigue sumando aunque no conste que se cargue.
