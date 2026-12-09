---
version_bump: patch
section: Fixed
---

### Fixed

- `safe_rmtree.py` (L13, auditoría externa de Codex, P1): la raíz se resolvía con `realpath()` dos veces y se abría por ruta; sustituir un antecesor escribible por un enlace entre ambas sacaba el borrado de la raíz validada. Ahora se resuelve una sola vez y se abre desde `/` componente a componente con `O_NOFOLLOW` sobre descriptores: si un antecesor se sustituye por un enlace, la apertura falla cerrado. Un antecesor renombrado y sustituido por un directorio real sigue siendo inherente a validar por ruta y no se cubre.
- `path-contain-lint.sh` (P2): marca también un borrado recursivo cuya orden sale de una variable a la que el fichero asigna `rm` (`cmd=rm; "$cmd" -rf "$x"`).
- `data-sovereignty-gate.sh` (P1): valida el esquema completo de la respuesta del decisor (exactamente `action`, `reason`, `label`, `confidence`, `hard_block`, con tipos y rangos) antes de aceptar ALLOW o WARN; una respuesta incompleta o con campos de más acaba en DENY. El mismo esquema se aplica en el puerto TS para OpenCode (`.opencode/plugins/guards/data-sovereignty-gate.ts`).
