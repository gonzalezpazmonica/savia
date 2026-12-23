---
version_bump: patch
section: Added
---

### Added

- Rescate de la PR #1771 (4/4, el único trozo que no estaba en main): `scripts/sonora-tests.sh [backend|frontend|all]` ejecuta los tests de Savia Sonora igual en local que en CI (SE-537). Dependencias solo desde lockfile (`uv sync --frozen`, `pnpm@10.34.9 install --frozen-lockfile`) y sin descargas de modelos: los tests que cargan pesos se saltan uno a uno con motivo (`scripts/sonora-tests-weights.txt`, plugin `scripts/lib/sonora_weights_skip.py`, que falla cerrado si la lista queda obsoleta). Test `tests/test-sonora-tests.bats`.
- Evidencia SE-537 (`docs/evidence/se537/`), reconciliación SE-308/SE-312 (`docs/evidence/sonora/se308-se312-reconciliacion.md`) y su registro mecánico en `docs/propuestas/planning.d/` (sin cambio de estado: la decisión es de la operadora).
- El workflow `.github/workflows/sonora-tests.yml` y el endurecimiento del reintento forzado de `scripts/push-pr.sh` (solo fuerza ante la línea `! [rejected] … (non-fast-forward|fetch first)` de git) son gobernanza tier 4 y SÍ van en esta rama (los aplicó la orquestadora desde el parche, no el trabajador): la PR debe clasificarse como tier 4 y la revisión humana debe cubrir ambos ficheros.
- `scripts/sonora-tests.sh frontend` falla pronto, con mensaje claro, si `node` es menor de 22.19 (el lockfile resuelve `undici@8.12.2`, que lo exige); antes vitest caía con 32 errores poco claros. El test `tests/test-sonora-tests.bats` mantiene su cobertura y `tests/test-rescate-1771-revision.bats` prueba la comprobación.
