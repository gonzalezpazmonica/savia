### Fixed

- 16 de los 19 usos de datos externos en aritmética de bash que dejaban `lint-aritmetica-sin-uint.sh` en rojo pasan por `scripts/lib/uint.sh`, sin ampliar la lista base. Los 3 restantes están en scripts de gobernanza y quedan en un parche aparte.
- `eval-suite-verdict.sh` daba PASS con un contador `Failed: 08` (error octal); ahora es FAIL.
- `tool-result-trim.sh` y `check-daemon-auth.sh` ya no ejecutan órdenes escondidas en `TOOL_RESULT_MAX_CHARS` o `SAVIA_STALE_THRESHOLD_SECONDS`.
- Cambios de entrada: se rechazan los ceros iniciales y los valores de más de 6 cifras (`TOOL_RESULT_MAX_CHARS` inválido vuelve a 5000).
