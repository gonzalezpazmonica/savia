---
version_bump: minor
section: Added
---

SE-511: `bash scripts/context-fixed-measure.sh --first-turn` mide los tokens reales del primer turno de las últimas sesiones de Claude Code (contadores de uso), con mediana, mínimo, máximo y n por modelo, y los desglosa por componente con el resto sin atribuir siempre visible. Cada cifra se marca como medida o estimada; lo que falta sale como «sin dato». No imprime contenido, rutas ni identificadores, y no llama a ningún modelo. Informa además de si la memoria externa (`@import` fuera del proyecto) llega a cargarse: con los imports externos sin aprobar, Claude Code no la carga, aunque `--frontends` sí la sume.
