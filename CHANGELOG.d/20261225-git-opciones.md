---
version_bump: patch
section: Security
---

### Security

- Bash y OpenCode: las órdenes git de consulta, descarga y envío se frenan cuando llevan una opción, una clave `-c`/`--config-env`, una variable de entorno o un transporte que ejecuta un programa o escribe un fichero (`git_op_targets.py --programs`). Tests en `tests/test-git-opciones-programas.bats`.
