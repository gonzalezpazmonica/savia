---
version_bump: patch
section: Added
---

### Added

- Piloto en sombra de «BATS Hook Tests»: el workflow `bats-sombra.yml` reparte en 7 grupos paralelos (pasos fijos en dos grupos, pasos finales y 4 grupos de la selección de suites) las mismas pruebas, con las mismas condiciones y la misma semántica de fallo. Corre junto al job actual, sin ser obligatorio y sin tocar `ci.yml`, la protección de main ni la cola de fusión. `scripts/ci-bats-sombra-compare.py` compara los dos flujos sobre el mismo SHA: pruebas, veredicto, tiempo de pared y minutos de runner, y marca como «NO VERIFICADO» lo que no puede medir.
