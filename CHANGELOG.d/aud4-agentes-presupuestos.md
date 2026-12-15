---
version_bump: patch
section: Fixed
---

### Fixed

- El límite de tiempo de los agentes ya no se puede saltar ignorando la señal de parada: tras un plazo de gracia se mata el proceso a la fuerza
- La comprobación de profundidad de invocación entre agentes rechaza ahora los ciclos (un agente que se llama a sí mismo, o a → b → a)
- La guarda de superficie falla cerrado si git no responde y rechaza enlaces simbólicos preparados para commit
- La consulta de presupuesto de tokens distingue un valor ausente (0) de uno inválido (error explícito)
- La canaria de degradación ya no da por sana una dependencia ausente (código 127)
