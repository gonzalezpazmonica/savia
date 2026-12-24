## Fixed

- La CI ejecuta siempre las suites que juzgan todo el repo (`scripts/ci-global-suites.txt`). Antes solo corrían si
  cambiaba la propia suite, y `main` podía quedar en rojo con la CI en verde. Un lint nuevo sin apuntar en la lista
  hace fallar `tests/test-ci-global-suites.bats`.
- Lo que ese hueco escondía: 20 entradas muertas fuera de la lista base de `lint-dato-en-programa.sh`, y
  `tests/test-ci-browser-checkout-credentials.bats` renombrada a `-persist` porque casaba con el patrón de secretos.
