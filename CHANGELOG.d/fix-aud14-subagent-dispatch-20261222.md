---
version_bump: patch
section: Fixed
---

### Fixed
- handback-resolve.sh: `SAVIA_HANDBACK_PARENT` solo admite nodos de la cadena de escalado (otro valor: exit 5); `--motivo`, `--contexto-dir` e `--intentos-restantes` ya no pueden inyectar campos en el artefacto.
- agent-depth-limit.sh: un `--max-depth` no decimal sale con error de uso en vez de dar PASS.
