---
version_bump: minor
section: Security
---

### Security

- L13: helper común `scripts/lib/path-contain.sh` (`require_safe_id`, `require_contained` con `realpath -m` y prefijo `ROOT/`, falla cerrado). `agent-surface-guard.sh` lo usa para `run_id`: un enlace simbólico en `.evo/` que sale fuera ya no se sigue, y los nombres con `..` se rechazan.
- `scripts/path-contain-lint.sh` lista los `rm -rf "$VAR"` de `scripts/` sin contención y los compara con la lista base congelada `scripts/path-contain.baseline`: uno nuevo falla, una entrada obsoleta avisa.
