---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de los guardas de credenciales (3 P1, 4 P2). Esta rama incluye los cambios de `.claude/hooks/`, `.githooks/pre-commit` y los tests. Toca el núcleo de gobernanza: la PR necesita revisión humana explícita.
  - Rutas N3/N4 en el índice de git: `scripts/check-staged-sensitive-paths.sh` valida lo que va en stage contra `config/sensitive-paths.yaml` y `pre-commit` lo invoca. Antes ningún control impedía el seguimiento.
  - Guarda de ficheros PAT: resuelve enlaces y `../` antes de clasificar, las excepciones de `tests/` y `docs/` valen por componente completo (`mytests/` ya no cuela), dentro de un repo solo cuenta lo que git confirma como ignorado, y solo el valor `off` desactiva el interruptor. `--path` sin valor sale 2 en vez de colgarse.
  - Guarda de credenciales en órdenes: un hash de git en otra parte de la orden ya no exime a un token de 40+ caracteres; se detecta `github_pat_`; se retira el segundo detector, inalcanzable.
  - Guarda de rutas sensibles: compara la ruta lógica (absoluta, `../`) y la física (enlaces resueltos) con el registro; basta que una sea protegida. Un enlace dentro del proyecto que apunta fuera (p. ej. la memoria activa N3) sigue bloqueando.
  - Los tres guardas bloquean (salida 2) si no pueden leer o interpretar la entrada o falta `jq`, en vez de permitir.
  - Tests: batería nueva `tests/test-aud3-credential-hooks.bats` y `tests/test-aud3-credential-staged.bats`, aserciones endurecidas (salida exacta 2 y motivo; fuera la tautología `assert True`) y el mutante de la excepción de hash git de `tests/bats/security-guardian-l4.bats` alineado con el patrón actual.
  - Sin un `jq` de confianza (tren c): el guard de ficheros PAT solo deja seguir una ruta literal simple en un JSON bien formado; los tres guardas resuelven sus binarios fuera del PATH que el agente puede escribir.
