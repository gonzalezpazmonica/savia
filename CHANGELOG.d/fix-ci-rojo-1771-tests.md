### Fixed

- Tests de CI en rojo en la PR #1771: `test-validate-ci-fresh.bats` (SE-425 AC2) comprueba ahora el gate OSV de lockfiles y que no quede `npm audit … || true` (el `npm audit` lo sustituyó SE-466 S4), y el fixture de `test-standards-compliance-gate-base-scanner.bats` incluye `scripts/lib/path-contain.sh`, que el gate exige desde la contención de temporales.
