---
version_bump: patch
section: Fixed
---

### Fixed

- SE-145: los 48 agentes cuya description no decía cuándo usarlos (judges de los tribunales, orquestadores, agentes de seguridad…) llevan ahora su frase de disparo, igual en `.claude/agents/` y `.opencode/agents/`, con el criterio de SE-209. Nuevo `scripts/agent-description-trigger-check.py` y su test, que también exige la misma description en ambos frontends. `AGENTS.md` regenerado.
- SE-146: `scripts/subagent-scope-guard-check.sh` y su test comprueban las 8 skills con `## Subagent Scope Guard` (antes solo se comprobaba la plantilla).
- SE-146 y SE-147 pasan a IMPLEMENTED con su prueba (decisión A4 de la operadora). SE-145 sigue APPROVED: la parte de los agentes está hecha, pero falta que la operadora decida con qué criterio se da por cerrada.
- SE-145: el comprobador lee entera una description que ocupa varias líneas (antes solo veía la primera).
