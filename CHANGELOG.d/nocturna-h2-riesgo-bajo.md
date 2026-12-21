---
version_bump: patch
section: Fixed
---

### Fixed

- Batería nocturna (incidente H2, causas C2, C3, C4, C5, C7 y C9): el teardown de `test-prompt-injection-parity` ya no convierte un skip en fallo; los dobles de `coherence-gates.sh` emiten `PASS coherence/<gate>` como el real (Coherence falla cerrado sin resultados); `test-consolidacion-node-requisito` comprueba el `export PATH=` que el hook escribe de verdad; el mutante de `dome-guard` se ancla a `PAYLOAD_TMP=""` y su guarda falla en el sitio correcto; HOOK-04 marca el silencio (`|| true`, `|| :`, `;`) y distingue el fallo cerrado (`|| exit N`, `|| { …; exit N; }` o `|| fail_closed` verificada).
