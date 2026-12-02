---
version_bump: patch
section: Security
---

### Security

- `scripts/exchange-ledger.sh` y `scripts/governance-audit-log.sh`: la entrada de los dos libros encadenados por hash se escribe con un programa Python constante y los datos por argv (L2). Antes, una comilla o `'''` en el contenido, el actor, la acción o el destino cambiaba el programa: añadía claves, falseaba `prev_hash` o ejecutaba código. Formato de salida y fórmula del hash sin cambios para valores normales.
- Test `tests/test-ledgers-dato-argv.bats`: valores hostiles vuelven intactos, cada línea es JSON, ningún centinela aparece y verify detecta un `prev_hash` alterado.
