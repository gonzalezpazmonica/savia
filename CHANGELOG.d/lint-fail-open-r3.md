---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lint-fail-open.sh` falla cerrado (salida 2) ante enlaces simbólicos u otros no regulares en el alcance, y los nombra en stderr (`NO_REGULAR: ruta`); antes daban PASS con el código enlazado sin analizar. El alcance incluye ahora el propio directorio `scripts`, `.claude/hooks` y `projects/<p>/scripts`, de modo que un enlace a directorio también cuenta.
- `tests/test-savia-monitor-deps-floor.bats` compara versiones con precedencia SemVer 2.0: `0.10.80-rc.1` ya no cumple el suelo `0.10.80`.
- `tests/test-data-sovereignty-gate-failclosed.bats`: el gate debe denegar si `sovereignty-decide.sh` devuelve salida vacía, sin `action` o desconocida (corrección del hook en el parche aparte `integra-saneo-lints-calidad-f7`; la lista base de FO2/FO3 se corrige en ese momento).
