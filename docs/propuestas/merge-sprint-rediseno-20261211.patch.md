# Parche de merge-sprint del rediseño (2026-12-11)

`merge-sprint-rediseno-20261211.patch` implementa el diseño de `merge-sprint-rediseno-20261211.md`. Va como parche
porque la autora tiene vetado editar `scripts/merge-sprint.sh`; lo aplica la operadora.

## Aplicar

```
git apply --check docs/propuestas/merge-sprint-rediseno-20261211.patch
git apply docs/propuestas/merge-sprint-rediseno-20261211.patch
```

Toca `scripts/merge-sprint.sh` y, porque I4 (Codex en todos los tiers) cambia el caso positivo de las suites
antiguas: los dobles de `gh` de `tests/test-merge-sprint{,-queue,-se500,-mutants}.bats`, el helper
`tests/helpers/merge-sprint-codex.bash` (`codex_receipt`), un caso de `-external.bats` (`neutral` pasa a `cancelled`,
mismo `status 3`) y el patrón `mergeQueue` de dos suites nuevas. Ninguna aserción se rebaja.

## Qué pasa a verde

En la rama, sin el parche, están en rojo los tests nuevos: `ci-failclosed`, `rediseno`, `revocacion-codex`, `codex`,
`tier4-ci-codex`. Con el parche pasan los 19 ficheros bats de merge-sprint (más `test-se498-f1-merge-sprint-adapter`).

## Efecto operativo

Un run en serie con re-sync cambia el head y el recibo de Codex deja de valer: la PR se aparca `codex_obsoleto`
(consecuencia 1 del diseño).
