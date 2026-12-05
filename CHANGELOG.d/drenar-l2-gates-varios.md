---
version_bump: patch
section: Security
---
- **`scripts/pre-push-security-gate.sh`, `scripts/rule-manifest-integrity.sh`**: las rutas y la fecha llegan al Python por argv a un programa constante (L2). Una ruta con comilla ya no rompe ni reescribe el programa; el veredicto es el mismo que con una ruta normal.
- **`scripts/ci-test-quality-gate.sh`**: el umbral va por argv y una puntuación no numérica (texto, null, booleano) cuenta como «calidad sin medir», nunca como aprobada (L2, L10).
- **`scripts/fix-survival-check.sh`**: `--days` se valida con `scripts/lib/uint.sh` antes de llegar a `date`, al Python de respaldo y al JSON; los contadores de la tasa van por argv (L1, L2).
- **`tests/test-gates-varios-argv.bats`**: rutas, umbral, puntuaciones y `--days` hostiles en los cuatro gates.
