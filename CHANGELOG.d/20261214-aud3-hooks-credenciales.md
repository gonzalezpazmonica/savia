---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los guardas de credenciales (3 P1, 4 P2). Los cambios en `.claude/hooks/` y `.githooks/pre-commit` van como parche aparte para que los aplique la orquestadora (`parches/rehacer-1230-a-c.patch`, rehecho sobre main); en esta rama quedan los tests y el control nuevo del índice.
  - Rutas N3/N4 en el índice de git: `scripts/check-staged-sensitive-paths.sh` valida lo que va en stage contra `config/sensitive-paths.yaml`; el parche lo conecta en `pre-commit`. Antes ningún control impedía el seguimiento.
  - Guarda de ficheros PAT: resuelve enlaces y `../` antes de clasificar, las excepciones de `tests/` y `docs/` valen por componente completo (`mytests/` ya no cuela), dentro de un repo solo cuenta lo que git confirma como ignorado, y solo el valor `off` desactiva el interruptor.
  - Guarda de credenciales en órdenes: un hash de git en otra parte de la orden ya no exime a un token de 40+ caracteres; se detecta `github_pat_`; se retira el segundo detector, inalcanzable.
  - Guarda de rutas sensibles: compara la ruta física relativa al proyecto (absoluta, `../` y enlaces antes esquivaban el registro).
  - Los tres guardas bloquean (salida 2) si no pueden leer o interpretar la entrada o falta `jq`, en vez de permitir.
  - Tests: batería nueva `tests/test-aud3-credential-hooks.bats` (en el parche) y `tests/test-aud3-credential-staged.bats` y aserciones endurecidas (salida exacta 2 y motivo; fuera la tautología `assert True`).
