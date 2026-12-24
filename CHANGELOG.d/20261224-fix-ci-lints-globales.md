## Fixed

- La CI ejecuta siempre las suites que juzgan todo el repo (`scripts/ci-global-suites.txt`). Antes solo corrían si
  cambiaba la propia suite, y `main` podía quedar en rojo con la CI en verde. Un lint o una lista base nuevos sin
  apuntar en la lista hacen fallar `tests/test-ci-global-suites.bats`. Una suite que barre el árbol sin lint propio
  hay que apuntarla a mano.
- Lo que ese hueco escondía: 20 entradas muertas fuera de la lista base de `lint-dato-en-programa.sh`;
  `tests/test-ci-browser-checkout-credentials.bats` renombrada a `-persist` porque casaba con el patrón de secretos;
  la enmienda de SE-453 sin un fichero que devuelve su propia orden; y 17 pasos de workflow que ejecutan guiones de
  la propia PR, ahora en `tests/baselines/lint-gate-codigo-pr.tsv` con su causa (ninguno es check obligatorio). El
  gate OSV de lockfiles queda como deuda: su arreglo toca `.github/`.
- El registro de `data-sovereignty-gate.sh` escapa la ruta de destino con `jq`: una ruta con comillas, barra
  invertida o salto de línea ya no rompe la línea ni inyecta campos.
- Los tests del ratchet fail-open pasan a `tests/test-lint-fail-open-ratchet.bats`, fuera de la lista global: cada
  uno ejecuta `ci-extended-checks.sh` entero (unos 22 minutos más por CI) y ese barrido ya corre en cada CI.
