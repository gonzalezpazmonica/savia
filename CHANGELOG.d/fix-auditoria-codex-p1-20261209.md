---
version_bump: patch
section: Fixed
---

### Fixed

- `lint-fail-open.sh` (FO1, #1777): ahora marca `|| true` sobre una orden de comprobación (`check_config || true`, `bash scripts/validate-x.sh || true`) aunque después no se lea `rc` ni `$?`. Destapó 10 casos ya existentes; no se arreglan en masa ni se silencian con excepciones nuevas: entran en `scripts/lint-fail-open.baseline` con su conteo exacto (FO1 pasa de 17 a 27; total 39 a 49). `|| true` sobre `mkdir`, `rm` o `cat` sigue sin marcarse.
- `osv-lockfile-audit.py` (#1794): con `--fail-on`, una dependencia de requirements sin pin `==` (`audit-probe>=1`) ya no se registra y da «pasa»: bloquea salvo excepción vigente de la línea base con id `unpinned:<fichero>:<línea>`. El requirements vendorizado de `external/anthropic-skills/mcp-builder` se fija con `==` (ver `20261209-fix-1800-pin-mcp-builder.md`), así que no hay excepciones `unpinned:` en la línea base y sus dependencias se consultan de verdad.
- `osv-lockfile-audit.py` (#1794): un lockfile versionado de un ecosistema no soportado (`yarn.lock`, `poetry.lock`, `Pipfile.lock`, `Gemfile.lock`, `composer.lock`, `go.sum`, etc.) ya no se ignora en silencio: la auditoría sale 2 nombrando el fichero.
