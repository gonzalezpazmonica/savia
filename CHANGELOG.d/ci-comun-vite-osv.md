---
version_bump: patch
section: Fixed
---

### Fixed

- Sonora sube vite de 6.4.4 a 6.4.6 (aviso crítico GHSA-p4f5-76q4-ffq7) sin añadir excepciones. Se corrigen dos tests BATS que también fallaban en main: el JSON inválido de `test-block-credential-leak.bats` y la línea base de OSV, que ahora admite avisos ajenos a la foto inicial solo si están acotados a un lockfile y tienen caducidad, y el test comprueba ese formato con el propio validador del gate (`load_baseline`), con casos de mutación (`lockfiles: "x"`, `caduca: "x"`, campos ausentes) que deben fallar.
