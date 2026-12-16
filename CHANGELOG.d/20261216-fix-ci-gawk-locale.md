### Fixed

- `scripts/validate-critical-facts-cap.sh --clean-clone` ya no falla en la CI de Ubuntu (gawk) bajo un locale UTF-8: el rango de bytes `[\200-\377]` que extrae los `@imports` daba «Invalid collation character». La extracción corre con `LC_ALL=C`, donde el rango son bytes también con mawk. Tests con gawk real en `tests/test-se487-clean-clone.bats` (saltan si no hay gawk; `GAWK_BIN` apunta a uno no instalado).
