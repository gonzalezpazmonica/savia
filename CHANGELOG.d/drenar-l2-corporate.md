---
version_bump: patch
section: Security
---
- **`scripts/corporate-attest.sh`**: la ruta de `REPO_ROOT`, el hash de la firma y la fecha llegan a Python por argv; una ruta con comilla ya no ejecuta código ni deja la versión o las declinaciones en «unknown». La fórmula de la firma y el formato no cambian.
- **`scripts/corporate-body-validate.sh`**: la ruta de la tarjeta va por argv; una tarjeta válida en una ruta con comilla deja de salir como «Not valid JSON» y una inválida sigue rechazada por sus errores reales.
- **`scripts/corporate-monotonicity-gate.sh`**: `fold_field` es un programa constante con el campo por argv y la entrada por stdin, sin concatenar fragmentos al texto que ejecuta Python.
- **`tests/test-corporate-l2-argv.bats`**: rutas con `'`, `'''`, `$(touch centinela)` e inyección Python válida; comprueba firma, veredicto y ausencia de centinela.
